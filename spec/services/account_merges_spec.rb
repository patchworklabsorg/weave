# frozen_string_literal: true

require "rails_helper"

RSpec.describe AccountMerges do
  include ActiveJob::TestHelper

  let(:admin) { create(:user, :superadmin, :verified) }
  let(:survivor) { create(:user, :verified, email: "keep@example.com") }
  let(:merged) { create(:user, :verified, email: "old@example.com") }
  let(:merge) { create(:account_merge, :confirmed, survivor:, merged_user: merged, requested_by: admin) }

  def complete! = described_class.complete(merge, by: admin).tap { |result| expect(result.errors).to eq([]) }

  def sent(event) = WebhookDelivery.where(event:).order(:id).map { |delivery| JSON.parse(delivery.payload)["data"] }

  describe "the reach of the merge" do
    # A new column that points at a user must be put in one of these lists, or
    # a merge silently drops it. Everything here is on purpose:
    # - deleted with the account, like in an account deletion
    # - audit records that stay without a link
    # - staff actions, which a merged account can't have (see blockers)
    def handled_in_code
      %w[access_requests.user_id access_requests.decided_by_id account_merges.survivor_id demographic_records.user_id
         developer_app_collaborators.user_id email_addresses.user_id group_memberships.user_id knots.user_id
         oauth_applications.owner_id users.manager_id]
    end

    def goes_with_the_account
      %w[
        app_sign_ins.user_id dormancy_warnings.user_id effective_group_memberships.user_id email_change_requests.user_id
        identity_slack_threads.user_id login_attempts.user_id oauth_access_grants.resource_owner_id oauth_access_tokens.resource_owner_id
        report_emails.user_id saml_sign_ins.user_id takeout_requests.user_id user_backup_codes.user_id user_magic_links.user_id user_passkeys.user_id user_sessions.user_id user_totps.user_id
      ]
    end

    def stays_as_audit = %w[residency_checks.user_id verification_events.user_id verifications.user_id]

    def staff_only
      %w[
        account_merges.completed_by_id account_merges.requested_by_id app_owners.created_by_id application_access_grants.created_by_id
        application_role_assignments.created_by_id application_roles.created_by_id break_glass_approvals.approver_id
        break_glass_decryptions.viewer_id break_glass_notices.delay_lifted_by_id break_glass_notices.delay_signed_off_by_id
        break_glass_notices.delayed_by_id break_glass_records.denied_by_id break_glass_records.requested_by_id group_grants.created_by_id group_nestings.created_by_id
        console_access_requests.user_id deletion_requests.reviewed_by_id guardian_consents.recorded_by_id
        guardian_consents.reviewed_by_id guardian_consents.revoked_by_id guardian_consents.verified_by_id
        guardian_contacts.added_by_id guardian_contacts.reports_chosen_by_id
        identity_governance_approvals.approver_id identity_governance_events.actor_id identity_governance_events.subject_id
        identity_governance_proposals.closed_by_id identity_governance_proposals.proposed_by_id identity_governance_proposals.subject_id
        identity_hardware_keys.revoked_by_id identity_hardware_keys.user_id impersonations.admin_id key_custody_challenges.user_id
        key_custody_events.actor_id key_custody_events.subject_id key_custody_key_sets.created_by_id key_custody_pending_shares.holder_id
        key_custody_shares.holder_id knot_change_requests.requested_by_id patch_role_assignments.created_by_id patch_roles.created_by_id
        patches.created_by_id residency_checks.decided_by_id residency_checks.pre_reviewer_id service_keys.created_by_id
        service_webhooks.created_by_id services.created_by_id sensitive_data_accesses.admin_id staging_mail_allowlist_entries.created_by_id
        thread_count_entries.recorded_by_id user_roles.granted_by_id user_roles.revoked_by_id user_roles.user_id
        user_sessions.impersonated_by_id verification_events.actor_id verifications.call_scheduled_by_id
        verifications.escalation_resolved_by_id verifications.pre_reviewer_id verifications.second_verifier_id verifications.verifier_id
      ]
    end

    it "covers every foreign key to users" do
      connection = ActiveRecord::Base.connection
      keys = connection.tables.flat_map do |table|
        connection.foreign_keys(table).select { |key| key.to_table == "users" }.map { |key| "#{table}.#{key.column}" }
      end
      moved = described_class::REPOINT.flat_map { |name, columns| columns.map { |column| "#{name.constantize.table_name}.#{column}" } }
      moved += described_class::UNIQUE.map { |name, rule| "#{name.constantize.table_name}.#{rule[:owner]}_id" }

      expect(keys - moved - handled_in_code - goes_with_the_account - stays_as_audit - staff_only).to eq([])
    end
  end

  describe ".complete" do
    it "deletes the duplicate and keeps an audit record that is its alias" do
      old_id = merged.p_id
      merged_db_id = merged.id

      complete!

      expect(User.exists?(merged_db_id)).to be(false)
      expect(merge.reload).to have_attributes(status: "completed", completed_by: admin, merged_p_id: old_id)
      expect(User.for_weave_id(old_id)).to eq(survivor)
      expect(PaperTrail::Version.where(item_type: "User", item_id: merged_db_id)).to exist
    end

    it "tells an app with a revoker to end the session of the old Weave ID" do
      Flipper.enable(:session_revokers)
      sign_in = create(:app_sign_in, user: merged)
      create(:application_revoker, application: sign_in.application)
      old_id = merged.p_id

      complete!

      expect(RevokerCall.sole).to have_attributes(subject: old_id, reason: "account_deleted", status: "pending")
    end

    it "signs the person in to the account that stays, with either confirmed email" do
      merged.email_addresses.create!(email: "unproven@example.com")

      complete!

      expect(User.find_for_any_email("old@example.com")).to eq(survivor)
      expect(survivor.reload.email).to eq("keep@example.com")
      expect(survivor.email_addresses.where(is_primary: true).pluck(:email)).to eq(["keep@example.com"])
      expect(EmailAddress.exists?(email: "unproven@example.com")).to be(false)
    end

    it "moves groups with their expiry, and keeps the survivor's own membership" do
      shared = create(:group)
      only_old = create(:group)
      create(:group_membership, group: shared, user: survivor)
      create(:group_membership, group: shared, user: merged)
      expires_at = 1.week.from_now.change(usec: 0)
      create(:group_membership, group: only_old, user: merged, expires_at:)

      complete!

      expect(shared.memberships.sole).to have_attributes(user: survivor)
      expect(only_old.memberships.sole).to have_attributes(user: survivor, expires_at:, added_by: admin)
    end

    it "moves the apps that the duplicate owns" do
      application = Doorkeeper::Application.create!(name: "App", redirect_uri: "https://app.example.com/cb")
      AppOwner.create!(application:, user: merged)

      complete!

      expect(application.app_owners.sole.user).to eq(survivor)
    end

    it "moves the developer apps of the duplicate, not to a collaborator, and turns on developer mode" do
      merged.update!(developer_mode: true)
      alone, shared = create_list(:developer_app, 2, owner: merged)
      collaborator = create(:developer_app_collaborator, :accepted, application: shared)

      complete!

      expect([alone, shared].map { |app| app.reload.owner }).to all(eq(survivor))
      expect(collaborator.reload).to have_attributes(status: "accepted", invited_by: survivor)
      expect(survivor.reload.developer_mode).to be(true)
      expect(merge.reload.summary["moved_ids"]).to include("Doorkeeper::Application.owner_id" => contain_exactly(alone.id, shared.id))
    end

    it "never leaves the survivor as both the owner and a collaborator of an app" do
      owned_by_merged = create(:developer_app, owner: merged)
      owned_by_survivor = create(:developer_app, owner: survivor)
      create(:developer_app_collaborator, :accepted, application: owned_by_merged, user: survivor)
      create(:developer_app_collaborator, :accepted, application: owned_by_survivor, user: merged)

      complete!

      expect([owned_by_merged, owned_by_survivor].map { |app| app.reload.owner }).to all(eq(survivor))
      expect(DeveloperAppCollaborator.count).to eq(0)
    end

    it "moves collaborations, except on an app that the survivor helps to manage already" do
      moving = create(:developer_app_collaborator, :accepted, user: merged)
      left = create(:developer_app_collaborator, :accepted, user: merged, status: "removed")
      kept = create(:developer_app_collaborator, :accepted, user: survivor)
      extra = create(:developer_app_collaborator, :accepted, application: kept.application, user: merged)

      complete!

      expect([moving, left, kept].map { |row| row.reload.user }).to all(eq(survivor))
      expect(DeveloperAppCollaborator.exists?(extra.id)).to be(false)
    end

    it "keeps an open invitation to an address that moves, and drops one to an address nobody confirmed" do
      merged.email_addresses.create!(email: "unproven@example.com")
      kept = create(:developer_app_collaborator, email: "old@example.com")
      dropped = create(:developer_app_collaborator, email: "unproven@example.com")

      complete!

      expect(DeveloperAppCollaborator.pending_for(survivor.reload)).to eq([kept])
      expect(DeveloperAppCollaborator.exists?(dropped.id)).to be(false)
    end

    it "moves permissions on groups, also over an expired one of the survivor" do
      group = create(:group)
      create(:group_grant, group:, grantee: survivor, expires_at: 1.hour.from_now).update_columns(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
      create(:group_grant, group:, grantee: merged)

      complete!

      expect(GroupGrant.sole).to have_attributes(grantee: survivor, group:, expires_at: nil)
    end

    it "ends the sessions, tokens, passkeys and sign-in links of the duplicate" do
      app = Doorkeeper::Application.create!(name: "App", redirect_uri: "https://app.example.com/cb", scopes: "openid")
      token = Doorkeeper::AccessToken.create!(application: app, resource_owner_id: merged.id, scopes: "openid", expires_in: 7200)
      link = User::MagicLink.issue!(merged)

      complete!

      expect(Doorkeeper::AccessToken.exists?(token.id)).to be(false)
      expect(User::MagicLink.exists?(link.id)).to be(false)
    end

    it "moves records and fills only the empty fields and slots" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
      survivor.update!(pronouns: "she/her", birthday: nil)
      merged.update!(pronouns: "they/them", phone_number: "+16175550123")
      disbursement = create(:grant_disbursement, user: merged)
      participation = create(:program_participation, user: merged)
      github = merged.social_profiles.create!(provider: "github", uid: "1", username: "ada")
      address = { line1: "1 Main St", city: "Springfield", state: "IL", postal_code: "62701", country: "US" }
      UserAddress.create!(addressable: survivor, address_type: "Shipping", **address)
      dropped = UserAddress.create!(addressable: merged, address_type: "Shipping", **address, line1: "2 Old St")
      billing = UserAddress.create!(addressable: merged, address_type: "Billing", **address)
      DemographicsVault.record(merged, { "gender_identity" => "woman" })

      complete!

      expect([disbursement, participation, github].map { |record| record.reload.user }).to all(eq(survivor))
      expect(survivor.reload).to have_attributes(pronouns: "she/her", phone_number: "+16175550123", birthday: merged.birthday)
      expect(UserAddress.exists?(dropped.id)).to be(false)
      expect(billing.reload.addressable).to eq(survivor)
      expect(DemographicsVault.answered?(survivor)).to be(true)
      expect(DemographicFold.count).to eq(0)
      expect(merge.reload.summary["moved"]).to include("GrantDisbursement" => 1, "EmailAddress" => 1, "UserAddress" => 1)
    end

    it "moves the Slack account to a survivor without one" do
      merged.update_columns(slack_id: "U1", slack_membership: "member", slack_coc_accepted_at: 1.day.ago) # rubocop:disable Rails/SkipsModelValidations

      expect { complete! }.to have_enqueued_job(SyncUserToSlackJob).with(survivor.id)

      expect(survivor.reload).to have_attributes(slack_id: "U1", slack_membership: "member")
      expect(survivor.groups.pluck(:slug)).to include("slack-members")
    end

    it "keeps the survivor's Slack account when both have one" do
      survivor.update_columns(slack_id: "U0") # rubocop:disable Rails/SkipsModelValidations
      merged.update_columns(slack_id: "U1") # rubocop:disable Rails/SkipsModelValidations

      complete!

      expect(survivor.reload.slack_id).to eq("U0")
      expect(merge.reload.summary["slack"]).to eq("not linked: U1")
    end

    it "keeps the duplicate's earlier checks as audit records, without their images" do
      create(:verification, :verified, user: survivor)
      failed = create(:verification, :failed, user: merged)

      complete!

      expect(failed.reload).to have_attributes(user_id: nil, document_purged_at: be_present, account_deleted_at: be_present)
      expect(survivor.identity_verified?).to be(true)
      expect(merge.reload.summary["verifications"]).to eq([failed.public_id])
    end

    it "sends user.merged and never user.deleted" do
      create(:service_webhook, event_type: "user.merged")
      create(:service_webhook, event_type: "user.deleted")
      old_id = merged.p_id

      complete!

      expect(sent("user.merged")).to eq([{ "user" => { "id" => survivor.p_id, "previous_id" => old_id } }])
      expect(sent("user.deleted")).to eq([])
    end

    it "follows a chain of merges" do
      complete!
      final = create(:user, :verified)
      second = create(:account_merge, :confirmed, survivor: final, merged_user: survivor.reload, requested_by: admin)
      described_class.complete(second, by: admin)

      expect(User.for_weave_id(merge.merged_p_id)).to eq(final)
    end

    it "keeps the survivor's own Slack profile values that the duplicate does not have" do
      survivor.update_columns(slack_title: "Builder") # rubocop:disable Rails/SkipsModelValidations
      merged.update_columns(slack_id: "U1") # rubocop:disable Rails/SkipsModelValidations

      complete!

      expect(survivor.reload).to have_attributes(slack_id: "U1", slack_title: "Builder")
    end

    it "replaces an expired membership of the survivor with the live one of the duplicate" do
      group = create(:group)
      create(:group_membership, group:, user: survivor, expires_at: 1.hour.from_now).update_columns(expires_at: 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
      create(:group_membership, group:, user: merged)

      complete!

      expect(group.memberships.sole).to have_attributes(user: survivor, expires_at: nil)
    end

    it "uses the Weave ID that the duplicate has at the merge" do
      merge
      merged.regen_pid

      complete!

      expect(merge.reload.merged_p_id).to eq(merged.p_id)
      expect(User.for_weave_id(merged.p_id)).to eq(survivor)
    end

    it "keeps the given consent when the other account only has a request" do
      asked = create(:guardian_consent, user: survivor)
      given = create(:guardian_consent, :granted, user: merged)

      complete!

      expect(asked.reload).to be_superseded
      expect(survivor.reload.current_guardian_consent).to eq(given)
    end

    it "keeps one of two unanswered guardian requests" do
      kept, dropped = [survivor, merged].map { |user| create(:guardian_consent, user:) }

      complete!

      expect(dropped.reload).to be_superseded
      expect(survivor.reload.current_guardian_consent).to eq(kept)
    end

    it "moves vouches, and records the ids of what moved" do
      entry = create(:thread_count_entry, user: merged)
      added = create(:group_membership, added_by: merged)
      edit = PublicActivity::Activity.create!(trackable: merged, owner: admin, key: "user.updated")
      report = create(:user, :verified, manager: merged)

      complete!

      expect(entry.reload.user).to eq(survivor)
      expect(edit.reload.trackable).to eq(survivor)
      expect(merge.reload.summary).to include("moved"     => include("ThreadCount::Entry" => 1),
                                              "moved_ids" => include("ThreadCount::Entry" => [entry.id], "User.manager_id" => [report.id],
                                                                     "Group::Membership.added_by_id" => [added.id]))
    end

    it "tells both addresses" do
      perform_enqueued_jobs { complete! }

      expect(ActionMailer::Base.deliveries.last(2).flat_map(&:to)).to contain_exactly("keep@example.com", "old@example.com")
    end

    it "works for an old account whose own fields no longer pass validation, and names the field if it must change it" do
      survivor.update_columns(last_name: "", pronouns: nil) # rubocop:disable Rails/SkipsModelValidations
      expect(survivor.reload).not_to be_valid
      merged.update!(pronouns: "they/them")

      result = described_class.complete(merge, by: admin)
      expect(result.errors.join(" ")).to include("Nothing changed", "Last name")
      expect(User.exists?(merged.id)).to be(true)

      merged.update_columns(pronouns: nil) # rubocop:disable Rails/SkipsModelValidations
      survivor.update_columns(birthday: merged.birthday) # rubocop:disable Rails/SkipsModelValidations
      complete!
    end

    it "refuses until both owners confirm, and after the request expires" do
      merge.update!(merged_confirmed_at: nil)
      expect(described_class.complete(merge, by: admin).errors).to eq(["Both owners must confirm first."])

      merge.update!(merged_confirmed_at: Time.current, expires_at: 1.minute.ago)
      expect(described_class.complete(merge, by: admin).errors).to eq(["This merge is not open."])
      expect(User.exists?(merged.id)).to be(true)
    end

    it "checks the blockers again" do
      create(:deletion_request, user: merged)

      expect(described_class.complete(merge, by: admin)).not_to be_success
      expect(User.exists?(merged.id)).to be(true)
    end

    it "changes nothing when a step fails" do
      group = create(:group)
      create(:group_membership, group:, user: merged)
      allow(DeletionPipeline).to receive(:keep_verification_audit!).and_raise(ActiveRecord::RecordNotDestroyed)

      expect(described_class.complete(merge, by: admin).errors.sole).to include("nothing changed")

      expect(group.memberships.sole.user).to eq(merged)
      expect(User.find_for_any_email("old@example.com")).to eq(merged)
      expect(merge.reload).to be_pending
    end
  end

  describe "deleting the account that stayed" do
    before do
      create(:service_webhook, event_type: "user.deleted")
      complete!
    end

    it "removes the alias and the history of the merged account, and names both IDs to services" do
      merged_db_id = merged.id
      request = create(:deletion_request, :approved, user: survivor.reload)

      expect(DeletionPipeline.run!(request)).to be_success

      expect(AccountMerge.count).to eq(0)
      expect(PaperTrail::Version.where(item_type: "User", item_id: merged_db_id)).not_to exist
      expect(sent("user.deleted")).to contain_exactly({ "user" => { "id" => survivor.p_id } }, { "user" => { "id" => merge.merged_p_id } })
    end
  end

  describe ".blockers" do
    subject(:blockers) { described_class.blockers(survivor, merged) }

    it "is empty for two plain accounts" do
      expect(blockers).to eq([])
    end

    {
      "the same account"                 => ->(s) { s.merged = s.survivor },
      "a locked account"                 => ->(s) { s.merged.lock! },
      "a staff role"                     => ->(s) { RoleGrants.grant!(s.merged, "staff", reason: "spec") },
      "a revoked staff role"             => lambda { |s|
        RoleGrants.grant!(s.merged, "staff", reason: "spec")
        RoleGrants.revoke!(s.merged, "staff", reason: "spec")
      },
      "the admin role"                   => ->(s) { s.merged.update!(role: "admin") },
      "a former admin"                   => lambda { |s|
        s.merged.update!(role: "admin")
        s.merged.update!(role: "user")
      },
      "a failed check, survivor open"    => lambda { |s|
        FactoryBot.create(:verification, user: s.survivor)
        FactoryBot.create(:verification, :failed, user: s.merged)
      },
      "a non-resident duplicate"         => lambda { |s|
        s.merged.residency_checks.create!(status: "decided", us_resident: false, decided_at: Time.current, source: "identity_call", evidence_type: "id_document")
      },
      "one voucher for both"             => lambda { |s|
        author = FactoryBot.create(:user, :admin, :verified)
        [s.survivor, s.merged].each { |user| FactoryBot.create(:thread_count_entry, user:, author:) }
      },
      "both vouch for one member"        => lambda { |s|
        user = FactoryBot.create(:user, :verified)
        [s.survivor, s.merged].each { |author| FactoryBot.create(:thread_count_entry, user:, author:, kind: "member_vouch", level: nil) }
      },
      "another merge that keeps it"      => ->(s) { FactoryBot.create(:account_merge, survivor: s.merged) },
      "two-factor only on the duplicate" => ->(s) { User::Totp.create!(user: s.merged, verified_at: Time.current) },
      "an Active Directory link"         => ->(s) { s.merged.update_columns(directory_object_guid: "guid") }, # rubocop:disable Rails/SkipsModelValidations
      "an open deletion request"         => ->(s) { FactoryBot.create(:deletion_request, user: s.survivor) },
      "different birthdays"              => ->(s) { s.merged.update!(birthday: 20.years.ago.to_date) },
      "a Knot on the duplicate"          => ->(s) { FactoryBot.create(:knot, user: s.merged) },
      "a check only on the duplicate"    => ->(s) { FactoryBot.create(:verification, :failed, user: s.merged) },
      "an open check on the duplicate"   => lambda { |s|
        FactoryBot.create(:verification, :verified, user: s.survivor)
        FactoryBot.create(:verification, user: s.merged)
      },
      "a check closed as ineligible"     => lambda { |s|
        FactoryBot.create(:verification, :verified, user: s.survivor)
        FactoryBot.create(:verification, :failed, user: s.merged).update_columns(escalation_resolution: "ineligible") # rubocop:disable Rails/SkipsModelValidations
      },
      "the same program and year twice"  => ->(s) { [s.survivor, s.merged].each { |user| FactoryBot.create(:program_participation, user:) } },
      "two guardian consents"            => ->(s) { [s.survivor, s.merged].each { |user| FactoryBot.create(:guardian_consent, :granted, user:) } },
      "a revoked guardian consent"       => lambda { |s|
        FactoryBot.create(:guardian_consent, :granted, user: s.merged)
        FactoryBot.create(:guardian_consent, :granted, user: s.survivor, status: "revoked", revoked_at: 1.hour.ago)
      },
      "a vouch between them"             => lambda { |s|
        FactoryBot.create(:thread_count_entry, user: s.survivor, author: s.merged, kind: "member_vouch", level: nil)
      }
    }.each do |name, setup|
      it "stops for #{name}" do
        accounts = Struct.new(:survivor, :merged).new(survivor, merged)
        setup.call(accounts)

        expect(described_class.blockers(accounts.survivor.reload, accounts.merged.reload)).not_to be_empty
      end
    end
  end

  describe ".request" do
    it "emails a different link to each account" do
      perform_enqueued_jobs { described_class.request(survivor:, merged:, reason: "Same person.", by: admin) }

      mails = ActionMailer::Base.deliveries.last(2)
      expect(mails.flat_map(&:to)).to contain_exactly("keep@example.com", "old@example.com")
      links = mails.map { |mail| mail.text_part.body.to_s[/account_merge\/([^\s?]+)/, 1] }
      expect(links.map { |token| AccountMerge.for_link_token(token).last }).to match_array(AccountMerge::SIDES)
    end

    it "is for a superadmin who outranks both accounts and is neither" do
      expect(described_class.request(survivor:, merged:, reason: "x", by: create(:user, :admin))).not_to be_success
      expect(described_class.request(survivor: admin, merged:, reason: "x", by: admin)).not_to be_success
      expect(described_class.request(survivor: create(:user, :owner), merged:, reason: "x", by: admin)).not_to be_success
    end

    it "needs a reason, and only one can be open" do
      expect(described_class.request(survivor:, merged:, reason: " ", by: admin)).not_to be_success
      expect(described_class.request(survivor:, merged:, reason: "x", by: admin)).to be_success
      expect(described_class.request(survivor:, merged:, reason: "x", by: admin)).not_to be_success
    end
  end
end
