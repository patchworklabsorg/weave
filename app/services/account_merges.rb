# frozen_string_literal: true

# Merges a duplicate account into the account that stays (docs/ACCOUNT_MERGES.md).
#
#   request  -> a superadmin names both accounts and writes a reason
#   confirm  -> the owner of each account opens the link sent to its email
#   complete -> a superadmin merges, in one transaction
#
# The merge moves the records of the duplicate to the survivor and then
# deletes the duplicate. It never picks a winner for something that decides
# trust or identity (a Knot, a role, a birthday, a guardian consent). Those
# are blockers: a person settles them first, or merges the other way round.
module AccountMerges
  # Columns that point at the account and only need the survivor's id.
  REPOINT = {
    "Ahoy::Visit"              => %w[user_id],
    "Ahoy::Event"              => %w[user_id],
    "BreakGlassRecord"         => %w[user_id],
    "BreakGlassNotice"         => %w[recipient_id],
    "DeletionRequest"          => %w[user_id],
    "DeveloperAppCollaborator" => %w[invited_by_id],
    "GrantDisbursement"        => %w[user_id],
    "Group"                    => %w[created_by_id],
    "Group::Membership"        => %w[added_by_id],
    "GuardianConsent"          => %w[user_id],
    "GuardianContact"          => %w[user_id],
    "Impersonation"            => %w[user_id],
    "ProgramParticipation"     => %w[user_id],
    "SensitiveDataAccess"      => %w[user_id],
    "ThreadCount::Entry"       => %w[user_id author_id]
  }.freeze

  # Rows of which an account has one per key. The survivor's row wins, and the
  # duplicate's row goes with the account.
  UNIQUE = {
    "ApplicationAccessGrant"    => { owner: "grantee", key: %w[application_id] },
    "ApplicationRoleAssignment" => { owner: "assignee", key: %w[role_id] },
    "PatchRoleAssignment"       => { owner: "assignee", key: %w[role_id] },
    "UserAddress"               => { owner: "addressable", key: %w[address_type] },
    "SocialProfile"             => { owner: "user", key: %w[provider] },
    "FunderConsent"             => { owner: "user", key: %w[funder] },
    "GroupGrant"                => { owner: "grantee", key: %w[group_id permission] },
    "AppOwner"                  => { owner: "user", key: %w[application_id] },
    "ReportOptOut"              => { owner: "user", key: %w[kind] }
  }.freeze

  # Empty fields of the survivor that take the duplicate's value.
  FILLED_FIELDS = %w[birthday phone_number pronouns developer_mode].freeze

  # Activity rows. There can be thousands, so the audit record only counts them.
  COUNTED_ONLY = %w[Ahoy::Visit Ahoy::Event Ahoy::Message].freeze

  class Refused < StandardError
    attr_reader :errors

    def initialize(errors)
      @errors = Array(errors)
      super(@errors.to_sentence)
    end

  end

  Result = Data.define(:merge, :errors) do
    def success? = errors.empty?
  end

  class << self
    def request(survivor:, merged:, reason:, by:)
      errors = permission_errors(survivor, merged, by) + blockers(survivor, merged)
      merge = AccountMerge.new(survivor:, merged_user: merged, reason: reason.to_s, requested_by: by)
      return Result.new(merge:, errors:) if errors.any?

      AccountMerge.transaction do
        # An expired request must not block a new one.
        AccountMerge.pending.where(merged_user_id: merged.id, expires_at: ..Time.current).update_all(status: "cancelled") # rubocop:disable Rails/SkipsModelValidations
        merge.save!
      end
      AccountMerge::SIDES.each { |side| AccountMergeMailer.confirm(merge, side).deliver_later }
      Result.new(merge:, errors: [])
    rescue ActiveRecord::RecordInvalid
      Result.new(merge:, errors: merge.errors.full_messages)
    rescue ActiveRecord::RecordNotUnique
      Result.new(merge:, errors: ["This account already has an open merge."])
    end

    # The owner of one account confirms from the emailed link. The link proves
    # the address, so it confirms the email too.
    def confirm!(merge, side)
      merge.with_lock do
        next false unless merge.open?

        merge.update!("#{side}_confirmed_at" => Time.current) if merge.confirmed_at(side).nil?
        merge.account(side).confirm_email_from_magic_link!
        true
      end
    rescue ActiveRecord::RecordInvalid => e
      # An old account can have a field that no longer passes validation.
      Rails.logger.error("[AccountMerges] #{merge.public_id} not confirmed: invalid #{e.record.class}: #{e.record.errors.attribute_names.join(', ')}")
      false
    end

    # side: the account whose owner stopped the merge.
    def decline!(merge, side) = close!(merge, "declined", side)

    def cancel!(merge, by:) = close!(merge, "cancelled", by.p_id)

    def complete(merge, by:)
      AccountMerge.transaction { complete!(merge, by) }
      SyncUserToSlackJob.perform_later(merge.survivor_id) if merge.summary["slack"] == "moved"
      AccountMerge::SIDES.each { |side| AccountMergeMailer.completed(merge, side).deliver_later }
      Result.new(merge:, errors: [])
    rescue Refused => e
      Result.new(merge: merge.reload, errors: e.errors)
    rescue ActiveRecord::RecordInvalid => e
      Rails.logger.error("[AccountMerges] #{merge.public_id} failed: invalid #{e.record.class}: #{e.record.errors.attribute_names.join(', ')}")
      Result.new(merge: merge.reload, errors: ["Nothing changed. Fix this on the account first:", *e.record.errors.full_messages.map { |message| "#{message}." }])
    rescue ActiveRecord::RecordNotDestroyed, ActiveRecord::StatementInvalid => e
      Rails.logger.error("[AccountMerges] #{merge.public_id} failed: #{e.class}")
      Result.new(merge: merge.reload, errors: ["The merge failed and nothing changed (#{e.class.name.demodulize})."])
    end

    # Why these two accounts can't merge now. Empty when they can.
    def blockers(survivor, merged)
      return ["Choose two different accounts."] if survivor == merged

      account_blockers(survivor, merged) + identity_blockers(survivor, merged) + record_blockers(survivor, merged)
    end

    def permission_errors(survivor, merged, by)
      return ["Only a superadmin can merge accounts."] unless by&.superadmin?
      return ["You can't merge your own account."] if [survivor, merged].include?(by)
      return [] if [survivor, merged].all? { |user| Admin::UserPolicy.new(by, user).manage? }

      ["You can only merge accounts below your own access level."]
    end

    private

    def close!(merge, status, closed_by)
      merge.with_lock { merge.pending? && merge.update!(status:, summary: { "closed_by" => closed_by }) }
    end

    def account_blockers(survivor, merged)
      [
        ("Both accounts must be active and unlocked." unless survivor.can_authenticate? && merged.can_authenticate?),
        # Staff actions name the person who did them, and some of those
        # records can't change. A role must not move without its grant rule.
        ("The account to merge has or had a staff role. Keep that account instead." if ever_staff?(merged)),
        ("The account to merge is linked to Active Directory. Keep that account instead." if merged.directory_object_guid.present?),
        # The records must not end up behind a weaker sign-in.
        ("The account to merge has two-factor sign-in, and the account to keep does not. Its owner must turn it on first." if merged.two_factor_on? && !survivor.two_factor_on?),
        ("One of the accounts has an open deletion request." if DeletionRequest.unfinished.exists?(user_id: [survivor.id, merged.id])),
        ("Another open merge keeps the account to merge. Complete or cancel that one first." if AccountMerge.live.exists?(survivor_id: merged.id))
      ].compact
    end

    # The permanent log also knows an admin who was demoted: that tier is a
    # column, so it leaves no user_roles row.
    def ever_staff?(user)
      user.admin? || user.user_roles.exists? || PrivilegedAttributeChange.exists?(user_id: user.id)
    end

    # The survivor must hold the identity record. A merge must not give a
    # person a pass that their account did not earn, or hide a refusal.
    def identity_blockers(survivor, merged)
      [
        ("The birthdays are different." if [survivor, merged].map(&:birthday).compact.uniq.many?),
        knot_blocker(survivor, merged),
        ("The account to merge has an identity check that is open, or closed as ineligible." if unsettled_identity?(merged)),
        ("The account to merge failed an identity check, and the account to keep is not verified. Keep the other account, or verify this one first." if failed_check_lost?(survivor, merged)),
        ("The account to merge was found not to be a US resident, and the account to keep was not." if residency_lost?(survivor, merged)),
        ("A guardian gave consent for both accounts. Revoke one first." if [survivor, merged].all?(&:guardian_consent_granted?)),
        ("A guardian revoked the consent for one account after giving it for the other. Revoke the other one too." if revocation_lost?(survivor, merged))
      ].compact
    end

    def knot_blocker(survivor, merged)
      if merged.knot
        return "Both accounts passed identity verification. The identity team must check them first." if survivor.knot

        return "The account to merge passed identity verification. Keep that account instead."
      end
      return unless merged.verifications.exists? && survivor.verifications.none?

      "Only the account to merge has identity checks. Keep that account instead."
    end

    def unsettled_identity?(user)
      user.verifications.in_progress.exists? || user.verifications.escalation_open.exists? ||
        user.verifications.exists?(escalation_resolution: "ineligible") || user.residency_checks.open.exists?
    end

    # A failed check starts a wait and rules out its verifier. Neither may
    # disappear with the account. When the account that stays has passed, the
    # duplicate often failed because of that pass.
    def failed_check_lost?(survivor, merged)
      merged.verifications.failed.exists? && !survivor.identity_verified?
    end

    def revocation_lost?(survivor, merged)
      consents = GuardianConsent.where(user_id: [survivor.id, merged.id])
      granted_at = consents.granted.maximum(:granted_at)
      granted_at.present? && consents.revoked.exists?(revoked_at: granted_at..)
    end

    def residency_lost?(survivor, merged)
      ResidencyFlow.us_resident?(merged) == false && ResidencyFlow.us_resident?(survivor) != false
    end

    def record_blockers(survivor, merged)
      both = [survivor.id, merged.id]
      vouches = ThreadCount::Entry.vouches.not_reversed
      overlap = ProgramParticipation.where(user_id: both).group(:program, :year).having("COUNT(*) > 1").exists?
      [
        ("Both accounts took part in the same program in the same year." if overlap),
        ("One account vouched for the other. Reverse the vouch first." if vouches.exists?(user_id: both, author_id: both)),
        ("One person vouched for both accounts. Reverse one of the vouches first." if vouched_twice?(vouches.where(user_id: both), :author_id)),
        ("Both accounts vouched for the same person. Reverse one of the vouches first." if vouched_twice?(vouches.where(author_id: both), :user_id))
      ].compact
    end

    # The ledger allows one active vouch for each voucher and member.
    def vouched_twice?(vouches, column) = vouches.where.not(column => nil).group(column).having("COUNT(*) > 1").exists?

    def complete!(merge, by)
      merge.lock!
      raise Refused, "This merge is not open." unless merge.open?
      raise Refused, "Both owners must confirm first." unless merge.confirmed?

      ids = [merge.survivor_id, merge.merged_user_id]
      # Not User#lock!: that locks the account.
      users = ids.sort.index_with { |id| User.lock.find_by(id:) }
      survivor, merged = users.values_at(*ids)
      raise Refused, "One of the accounts is gone." unless survivor && merged

      errors = permission_errors(survivor, merged, by) + blockers(survivor, merged)
      raise Refused, errors if errors.any?

      summary = move!(survivor, merged, by)
      # Before the account goes: its delete removes the requests that did not
      # complete.
      # The Weave ID can have changed since the request (User#regen_pid).
      merge.update!(status: "completed", completed_by: by, completed_at: Time.current, merged_p_id: merged.p_id, summary:)
      delete_merged!(survivor, merged)
      merge.association(:merged_user).reset
      merge.association(:survivor).reset
    end

    # Returns what moved, for the audit record: the count for each model, and
    # the ids of the rows, because the rows no longer name the old account.
    def move!(survivor, merged, by)
      summary = {
        "slack"           => slack_outcome(survivor, merged),
        "verifications"   => merged.verifications.map(&:public_id),
        "merged_email_id" => merged.primary_email_address&.id
      }
      settle_guardian_requests!(survivor, merged)
      moved = repoint!(survivor, merged)
      moved["EmailAddress"] = move_emails!(survivor, merged)
      moved["Group::Membership"] = move_memberships!(survivor, merged, by)
      moved["AccessRequest"] = move_access_requests!(survivor, merged)
      moved.merge!(move_developer_apps!(survivor, merged))
      # An expired row of the survivor holds the unique slot until its job runs.
      GroupGrant.expired.where(grantee: survivor).find_each(&:destroy!)
      UNIQUE.each { |name, rule| moved[name] = move_unless_taken!(name.constantize, survivor, merged, **rule) }
      DemographicsVault.transfer!(from: merged, to: survivor)
      # The records and aliases of earlier merges into the duplicate.
      repoint_rows!(AccountMerge.where(survivor_id: merged.id), survivor_id: survivor.id)
      changes = profile_changes(survivor, merged)
      survivor.reload.update!(changes) if changes.any?
      moved = moved.compact_blank
      summary.merge("moved" => moved.transform_values(&:size), "moved_ids" => moved.except(*COUNTED_ONLY))
    end

    def slack_outcome(survivor, merged)
      return "none" if merged.slack_id.blank?

      survivor.slack_id.blank? ? "moved" : "not linked: #{merged.slack_id}"
    end

    # A request that no guardian answered must not compete with the consent or
    # the request of the other account. Two given consents are a blocker.
    def settle_guardian_requests!(survivor, merged)
      return unless [survivor, merged].all? { |user| user.guardian_consents.live.exists? }

      extra = merged.guardian_consent_granted? ? survivor : merged
      extra.guardian_consents.pending.find_each(&:supersede!)
    end

    # Returns the ids of the rows it changed.
    def repoint_rows!(rows, **changes)
      ids = rows.pluck(:id)
      rows.klass.where(id: ids).update_all(changes) # rubocop:disable Rails/SkipsModelValidations
      ids
    end

    def repoint!(survivor, merged)
      moved = {}
      REPOINT.each do |name, columns|
        columns.each do |column|
          key = column == "user_id" ? name : "#{name}.#{column}"
          moved[key] = repoint_rows!(name.constantize.where(column => merged.id), column.to_sym => survivor.id)
        end
      end
      moved["Ahoy::Message"] = repoint_rows!(Ahoy::Message.where(user_type: "User", user_id: merged.id), user_id: survivor.id)
      # What admins did to the account, for its audit log.
      moved["PublicActivity::Activity"] = repoint_rows!(PublicActivity::Activity.where(trackable_type: "User", trackable_id: merged.id), trackable_id: survivor.id)
      moved["LockboxAudit"] = repoint_rows!(LockboxAudit.where(subject_type: "User", subject_id: merged.id), subject_id: survivor.id)
      moved["AccessRequest.decided_by_id"] = repoint_rows!(AccessRequest.where(decided_by_id: merged.id), decided_by_id: survivor.id)
      moved["User.manager_id"] = repoint_rows!(User.where(manager_id: merged.id).where.not(id: survivor.id), manager_id: survivor.id)
      moved
    end

    # An address that nobody confirmed proves nothing, so it does not move.
    def move_emails!(survivor, merged)
      repoint_rows!(EmailAddress.where(user_id: merged.id).confirmed, user_id: survivor.id, is_primary: false, updated_at: Time.current)
    end

    def move_access_requests!(survivor, merged)
      waiting = AccessRequest.where(user_id: survivor.id, status: "pending").select(:application_id)
      requests = AccessRequest.where(user_id: merged.id)
      repoint_rows!(requests.where.not(status: "pending").or(requests.where.not(application_id: waiting)), user_id: survivor.id)
    end

    # The apps the member made, and the apps they help to manage (DeveloperApps).
    # This must run before the account goes: its delete gives each app to a
    # collaborator, or deletes the app.
    def move_developer_apps!(survivor, merged)
      owned = repoint_rows!(Doorkeeper::Application.where(owner_id: merged.id), owner_id: survivor.id)
      # The owner of an app is not also its collaborator.
      DeveloperAppCollaborator.accepted.where(application_id: owned, user_id: survivor.id).find_each(&:destroy!)

      managed = survivor.developer_apps.ids + survivor.developer_app_collaborations.accepted.pluck(:application_id)
      rows = DeveloperAppCollaborator.where(user_id: merged.id)
      joined = repoint_rows!(rows.where.not(status: "accepted").or(rows.where.not(application_id: managed)), user_id: survivor.id)
      { "Doorkeeper::Application.owner_id" => owned, "DeveloperAppCollaborator" => joined }
    end

    def move_unless_taken!(model, survivor, merged, owner:, key:)
      polymorphic = model.column_names.include?("#{owner}_type")
      rows = ->(user) { model.where({ "#{owner}_id" => user.id }.merge(polymorphic ? { "#{owner}_type" => "User" } : {})) }
      taken = rows.call(survivor).pluck(*key)
      free = rows.call(merged).pluck(:id, *key).reject { |_id, *values| taken.include?(values.one? ? values.first : values) }
      repoint_rows!(model.where(id: free.map(&:first)), "#{owner}_id": survivor.id)
    end

    # New rows, not an update: services learn of each one from
    # group.member_added, and of the old one from group.member_removed.
    # System groups follow the survivor's own attributes (SystemGroups).
    def move_memberships!(survivor, merged, by)
      own = Group::Membership.where(user_id: survivor.id)
      moving = Group::Membership.active.manual.where(user_id: merged.id).where.not(group_id: own.active.select(:group_id)).includes(:group).select(&:group)
      # An expired row of the survivor holds the unique slot until its job runs.
      own.where(group_id: moving.map(&:group_id)).find_each(&:destroy!)
      moving.map do |membership|
        Group::Membership.create!(group: membership.group, user: survivor, expires_at: membership.expires_at, added_by: by).id
      end
    end

    def profile_changes(survivor, merged)
      # Read through the methods, not merged[column], so an encrypted field is
      # decrypted and encrypted again.
      columns = FILLED_FIELDS.select { |column| survivor.public_send(column).blank? && merged.public_send(column).present? }
      # A user has one Slack account. The survivor's link wins. Without one,
      # the Slack profile of the duplicate moves.
      columns += User.attribute_names.grep(/\Aslack_/).grep_v(/_ciphertext\z/).reject { |column| merged.public_send(column).nil? } if slack_outcome(survivor, merged) == "moved"
      columns.index_with { |column| merged.public_send(column) }
    end

    # What is left on the duplicate goes the same way as in an account
    # deletion: sessions, tokens, passkeys and sign-in links are destroyed. Its
    # earlier identity checks stay as audit records without a link, and their
    # ID images go now.
    def delete_merged!(survivor, merged)
      DeletionPipeline.keep_verification_audit!(merged, Time.current)
      merged = User.find(merged.id)
      merged.merged_into = survivor
      merged.destroy!
    end

  end
end
