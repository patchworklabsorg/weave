# frozen_string_literal: true

# The steps of identity verification, with what each one sets off (see
# Verification and docs/KYC.md).
#
#   member submits an ID -> identity team pre-review -> "Document OK"
#     -> call time agreed by email or Slack -> live call -> decision
#
# - A document problem at pre-review goes back to the member with a note. The
#   member submits a new attempt at once.
# - A failed call starts a cooldown. Then the member runs the full flow again,
#   and a different verifier must run the call: nobody who failed the member
#   before can verify them again.
# - After a configured number of failed calls, the attempt goes to the
#   identity team lead instead. The lead allows one more round or closes the
#   case (ineligible).
#
# The digital ID path (verification_method "digital_id_call", see
# DigitalIdProvider): an outside provider checks the ID in place of the upload
# and the pre-review. Weave gets no image. At a pass it reads the values on
# the ID from the provider, gives them to the Knot and tells the provider to
# delete its copy.
#
#   member starts the check -> the provider approves -> verified, with no call
#
# The attempt waits (awaiting_call, with Verification#digital_id_hold) when
# something is missing:
#   guardian        the member is under 18: the guardian does their own ID check
#   details         a verifier types the country of birth or the US state
#   call            a call: the Knot found a match, or the guardian can't or
#                   does not want to do the check
#   requested_call  a call: a verifier asked for it
#
# Each step adds a VerificationEvent. Nobody verifies their own account. A
# key holder may verify, but the lead verifier on a member's calls can't
# approve break-glass access for that member (see BreakGlass.may_approve?).
module VerificationFlow
  Result = Data.define(:verification, :errors) do
    def success? = errors.empty?
  end

  OUTCOMES = %w[verified failed].freeze
  DETAILS_MISMATCH_REASON = "The details on the ID don't match the account."
  # What a verifier can type for the provider (see give_digital_id_details).
  DETAIL_KEYS = %i[country_of_birth issuing_region].freeze
  # The error keys of a name or birthday that does not match the account.
  MISMATCH_KEYS = %i[identifiers_legal_name identifiers_date_of_birth].freeze

  class << self
    # Why the user can't submit an attempt now, or nil when they can.
    def submission_blocker(user)
      return :under_minimum_age if user.under_minimum_age?
      return :no_birthday if user.birthday.nil?

      latest = user.latest_verification
      return not_open_blocker if latest.nil?
      return :verified if latest.standing_pass?
      return :ineligible if latest.ineligible?
      return :in_progress if latest.in_progress?
      return :escalated if latest.escalation_open?
      return :cooldown if latest.failed? && latest.retry_available_at.future?

      not_open_blocker
    end

    # ID checks open after the key ceremony, and pause while the key set is
    # compromised: pre-review seals each image to the active key set.
    def not_open_blocker = KeyCustody.open? ? nil : :not_open

    # The member submits an ID image ahead of the call. A member whose ID
    # is not a US driver's license, learner's permit or state ID with a
    # current US address may add a residency proof document (see
    # ResidencyFlow).
    def submit(user, document:, document_type:, verification_method: "document_call", residency_document: nil,
               residency_evidence_type: nil)
      digital = verification_method == "digital_id_call"
      verification = Verification.new(user:, verification_method:, document_type: (document_type.presence unless digital))
      if residency_document.present? && ResidencyCheck::UPLOAD_EVIDENCE.exclude?(residency_evidence_type.to_s)
        return failure(verification, residency_evidence_type: I18n.t("residency.errors.evidence_type_or_remove"))
      end
      if residency_document.blank? && ResidencyCheck::UPLOAD_EVIDENCE.include?(residency_evidence_type.to_s)
        return failure(verification, residency_document: I18n.t("residency.errors.document_missing"))
      end
      if verification.digital_id_call? && !DigitalIdProvider.available_to?(user)
        return failure(verification, verification_method: I18n.t("verification.errors.digital_id_unavailable"))
      end

      # The conversion runs before anything is stored, so only the converted
      # image is ever kept.
      attachable = nil
      if document.present? && verification.document_call?
        begin
          attachable = converted_attachable(document)
        rescue IdDocumentConverter::Refused => e
          Rails.logger.info("ID upload refused: #{e.message}")
          return failure(verification, id_document: I18n.t("verification.errors.document_unsupported"))
        end
      end

      # A row lock on the user stops two submissions from racing. (Not
      # User#with_lock: User#lock! locks the account.)
      Verification.transaction do
        User.lock.find(user.id)
        blocker = submission_blocker(user)
        return failure(verification, base: I18n.t("verification.blockers.#{blocker}")) if blocker

        verification.previous_attempt = user.latest_verification
        verification.id_document.attach(attachable) if attachable
        verification.save || raise(ActiveRecord::Rollback)
        VerificationEvent.record!(verification, :submitted, actor: user, verification_method:,
                                                            document_type: verification.document_type)
        if residency_document.present?
          ResidencyFlow.attach_to_submission!(verification, document: residency_document, evidence_type: residency_evidence_type)
        end
      end
      return failure(verification, verification.errors.to_hash.transform_values(&:first)) unless verification.persisted?

      # A digital ID attempt has nothing for the team yet (see start_digital_id).
      NotifyIdentityTeamJob.perform_later("verification_submitted", verification) unless verification.digital_id_call?
      Result.new(verification:, errors: {})
    rescue IdDocumentConverter::Refused, ActiveRecord::RecordInvalid => e
      Rails.logger.info("Residency upload refused: #{e.message}")
      failure(Verification.new(user:, verification_method:, document_type: document_type.presence),
              residency_document: I18n.t("verification.errors.document_unsupported"))
    end

    # -- The digital ID path ---------------------------------------------

    # Opens the provider's check for a digital ID attempt, the first time or
    # again. Returns the URL that the member opens, or nil when the provider
    # can't be reached. A session from before is deleted at the provider.
    def start_digital_id(verification, return_url:)
      return nil unless verification.digital_id_pending? && DigitalIdProvider.available_to?(verification.user) && not_open_blocker.nil?

      provider = DigitalIdProvider.fetch!
      before = verification.digital_id_session_id
      DigitalIdProvider.delete_session(verification) if before.present?
      session = provider.start(verification, return_url:)
      won = verification.with_lock do
        # A second start at the same time (a double click) got here first.
        next false unless verification.digital_id_pending? && verification.digital_id_session_id == before

        verification.update!(digital_id_provider: provider.key, digital_id_session_id: session.id)
        VerificationEvent.record!(verification, :digital_id_started, actor: verification.user, provider: provider.key)
        true
      end
      # Nothing points at the new session, so nothing would delete it later.
      unless won
        DigitalIdProvider.discard_session(session.id)
        return nil
      end
      NotifyIdentityTeamJob.perform_later("digital_id_started", verification)
      DigitalIdUsageJob.perform_later
      session.url
    rescue DigitalIdProvider::Error => e
      Rails.logger.error("Digital ID check not started for #{verification.public_id}: #{e.message}")
      # The provider refuses a start when the credit is used up.
      DigitalIdUsageJob.perform_later
      nil
    end

    # Reads the state of the check from the provider and moves the attempt:
    # approved -> awaiting_call, declined or expired -> the member starts
    # again. Safe to call again and again. Returns true when the attempt
    # moved. Raises DigitalIdProvider::Error when the provider can't be read.
    def refresh_digital_id(verification)
      return false unless verification.digital_id_pending? && verification.digital_id_session_id.present?

      check = DigitalIdProvider.fetch!.check(verification)
      case check.state
      when :approved then digital_id_approved(verification, check.reading)
      when :declined, :expired then close_digital_id(verification, reason: check.state)
      when :review then digital_id_in_review(verification)
      else false
      end
    end

    # Looks again at a digital ID attempt that waits: the guardian passed the
    # ID check, or an admin reviewed the consent. The attempt passes with no
    # call, or gets its new hold. It stays as it is when a verifier asked for
    # a call or when a call is booked. Returns true on a pass. Raises
    # DigitalIdProvider::Error when the provider can't be read.
    def pass_waiting_digital_id(verification)
      result = settle_waiting(verification)
      # It can never pass by itself (the account changed, or the reading is
      # gone), so a person decides.
      if result == :not_waiting && verification&.user
        hold_for_call(verification, "call", from: ["guardian"], reason: "no_automatic_pass", kind: "digital_id_passed")
      end
      result.nil?
    end

    # pass_waiting_digital_id now, or in a job with retries when the provider
    # does not answer.
    def pass_waiting_or_retry(verification)
      pass_waiting_digital_id(verification)
    rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured => e
      Rails.logger.warn("Waiting attempt #{verification.public_id} not read: #{e.message}")
      SettleWaitingAttemptsJob.perform_later(verification.id)
      false
    end

    # An attempt that waits for the guardian, but does not have to any more:
    # the guardian passed or can't do the check, or the member turned 18.
    def guardian_wait_over?(verification)
      user = verification.user
      return false unless user && verification.awaiting_call? && verification.digital_id_hold == "guardian"

      !user.minor? || !GuardianIdCheck.enabled? || user.guardian_id_checked? || GuardianIdCheck.call_needed?(user)
    end

    # The verifier gives what the provider could not read (the "details"
    # hold): the country of birth, or the US state of the ID. The attempt then
    # passes with no call, or gets a call when the Knot finds a match. Raises
    # DigitalIdProvider::Error when the provider can't be read.
    def give_digital_id_details(verification, by:, country_of_birth: nil, issuing_region: nil)
      return failure(verification, base: I18n.t("verification.team.not_allowed")) unless identity_member?(by, verification)
      return failure(verification, base: I18n.t("verification.team.no_details_needed")) unless verification.digital_id_hold == "details"
      if excluded_verifier_ids(verification.user).include?(by.id)
        return failure(verification, base: I18n.t("verification.team.failed_before"))
      end

      bootstrap_error = IdentityGovernance.bootstrap_decision_error(by, verification.user)
      return failure(verification, base: bootstrap_error) if bootstrap_error

      hold = settle_waiting(verification, by:, country_of_birth:, issuing_region:)
      return failure(verification, base: I18n.t("verification.team.details_missing")) if hold == "details"
      return failure(verification, base: I18n.t("verification.team.not_waiting")) if hold == :not_waiting

      Result.new(verification:, errors: {})
    end

    # A verifier lets an attempt from before the holds (digital_id_hold nil)
    # use the rules of today: it passes with no call, or it gets a hold like a
    # new attempt. A booked call stays. Raises DigitalIdProvider::Error when
    # the provider can't be read, and then nothing changes.
    def skip_call(verification, by:)
      return failure(verification, base: I18n.t("verification.team.not_allowed")) unless identity_member?(by, verification)
      if excluded_verifier_ids(verification.user).include?(by.id)
        return failure(verification, base: I18n.t("verification.team.failed_before"))
      end

      bootstrap_error = IdentityGovernance.bootstrap_decision_error(by, verification.user)
      return failure(verification, base: bootstrap_error) if bootstrap_error
      return failure(verification, base: I18n.t("verification.team.not_waiting")) unless verification.call_skippable?

      reading = digital_id_reading(verification)
      if verification.user.nil? || reading.nil? || account_mismatches(verification.user, reading).any?
        return failure(verification, base: I18n.t("verification.team.not_waiting"))
      end

      skipped = verification.with_lock do
        next false unless verification.call_skippable?

        verification.update!(digital_id_hold: "call")
        VerificationEvent.record!(verification, :call_skip_requested, actor: by)
        true
      end
      return failure(verification, base: I18n.t("verification.team.not_waiting")) unless skipped

      # The same reading decides, so the provider can't fail half way.
      settle_waiting(verification, reading:)
      Result.new(verification:, errors: {})
    end

    # An identity team member wants to talk to the member (or the guardian)
    # before a pass. From then on only a call decides the attempt.
    def request_call(verification, by:)
      return false unless identity_member?(by, verification)

      hold_for_call(verification, "requested_call", from: [nil, *Verification::DIGITAL_ID_HOLDS] - ["requested_call"], by:,
                                                    reason: "verifier", kind: "call_requested")
    end

    # The guardian can't or does not want to do the ID check (see
    # GuardianIdCheck.call_needed?), so the attempt needs a call. reason goes
    # in the audit record: chose_call, tries_used or offline_consent.
    def guardian_needs_call(user, reason:)
      verification = user&.latest_verification
      return false if verification.nil?

      hold_for_call(verification, "call", from: ["guardian"], reason:, kind: "guardian_call")
    end

    # Ends a digital ID attempt without a call. The member can start a new
    # attempt at once, with the provider or with an upload. reason is a key
    # of verification.digital_id.closed in the locale file. The member sees
    # that text. The provider is told to delete its copy.
    def close_digital_id(verification, reason:, actor: nil)
      note = I18n.t("verification.digital_id.closed.#{reason}", provider: digital_id_provider_name)
      verification.with_lock do
        return false unless verification.digital_id_pending?

        verification.assign_attributes(resubmission_note: note, pre_reviewed_at: Time.current)
        verification.close_digital_id!
        VerificationEvent.record!(verification, :digital_id_closed, actor:, reason: reason.to_s)
      end
      notify_member(verification) unless actor
      NotifyIdentityTeamJob.perform_later("digital_id_closed", verification)
      DeleteDigitalIdSessionJob.perform_later(verification.id) if verification.digital_id_session_id.present?
      true
    end

    # What the provider read from the ID, for the call page. Nil when the
    # check has no approved reading. Never stored.
    def digital_id_reading(verification)
      return nil if verification.digital_id_session_id.blank?

      DigitalIdProvider.fetch!.check(verification).reading
    end

    # The verifier records the outcome of a digital ID call. The provider
    # checked the ID, the face, the name and the birth date, so the verifier
    # gives only the outcome and what the provider could not read: the country
    # of an unclear place of birth, and the US state of a licence.
    #
    # - Age: a pass needs the birth date on the ID to match the account, so it
    #   is consistent. Region: nobody checks it on this path, so it stays nil.
    # - Residency: the same as a pass with no call (see residency_from).
    # - Reason: a fail needs one. A pass without one gets a standard text.
    #
    # Raises DigitalIdProvider::Error when a pass can't read the provider. A
    # fail does not read it.
    def decide_digital_id(verification, by:, outcome:, reason: nil, country_of_birth: nil, issuing_region: nil, **)
      passing = outcome == "verified"
      reading = digital_id_reading(verification) if passing
      identifiers = digital_id_identifiers(reading, country_of_birth:, issuing_region:)
      reason = reason.presence || (I18n.t("verification.digital_id.call_reason", provider: digital_id_provider_name) if passing)
      decide(verification, by:, outcome:, reason:, identifiers:, age_consistent: (true if passing), region_consistent: nil,
                           residency: residency_from(reading), **)
    end

    # The identifiers for a pass of a digital ID call: the provider's values,
    # plus what the verifier typed. The place of birth gives the country when
    # it names one. No place of birth on the ID counts as "not shown". Never
    # stored.
    def digital_id_identifiers(reading, country_of_birth: nil, issuing_region: nil)
      return nil if reading.nil?

      VerificationIdentifiers.new(
        document_type: reading.document_type, issuing_country: reading.issuing_country, document_number: reading.document_number,
        national_id: reading.national_id, national_id_absent: reading.national_id.nil?,
        legal_name: reading.legal_name, date_of_birth: reading.date_of_birth,
        issuing_region: reading.issuing_region || issuing_region.to_s.strip.upcase.presence,
        country_of_birth: reading.country_of_birth || country_of_birth.to_s.strip.upcase.presence,
        # "No place of birth" only when the ID shows none: a city alone needs its country.
        country_of_birth_absent: reading.place_of_birth.nil? && country_of_birth.blank?
      )
    end

    # An identity team member takes the attempt for pre-review. Only they can
    # see the image while it is in pre-review.
    def start_pre_review(verification, by:)
      return false unless identity_member?(by, verification) && verification.document_call?

      verification.with_lock do
        return false unless verification.submitted?

        verification.assign_attributes(pre_reviewer: by, pre_review_started_at: Time.current)
        verification.start_pre_review!
        VerificationEvent.record!(verification, :pre_review_started, actor: by)
      end
      NotifyIdentityTeamJob.perform_later("pre_review_started", verification, actor: by)
      true
    end

    # Another identity team member takes over a pre-review (for example when
    # the pre-reviewer is away). The hand-over is logged with the old and the
    # new pre-reviewer. From then on only the new pre-reviewer can see the
    # image and mark the document OK.
    def take_over_pre_review(verification, by:)
      return false unless identity_member?(by, verification)

      verification.with_lock do
        return false unless verification.pre_review? && verification.pre_reviewer_id != by.id

        from_id = verification.pre_reviewer_id
        verification.update!(pre_reviewer: by)
        VerificationEvent.record!(verification, :pre_review_taken_over, actor: by, from_pre_reviewer_id: from_id,
                                                                        to_pre_reviewer_id: by.id)
      end
      NotifyIdentityTeamJob.perform_later("pre_review_taken_over", verification, actor: by)
      true
    end

    # The pre-reviewer opens the ID image. The view is logged before the image
    # is decrypted. Returns the image bytes, or nil when not permitted. Any
    # other decryption needs a break-glass request (see BreakGlass).
    def pre_review_document(verification, by:)
      return nil unless verification.pre_review? && verification.pre_reviewer_id == by&.id && by.identity_team
      return nil unless verification.document_stored?

      VerificationEvent.record!(verification, :document_viewed, actor: by, context: "pre_review")
      IdDocumentVault.pre_review_read(verification)
    end

    # A document problem: the member submits again, with this note.
    #
    # Pre-review ends here, so the image is sealed to the master public key
    # and the Lockbox copy is destroyed (IdDocumentVault.seal!). Returns false
    # when key custody is not set up.
    def reject_document(verification, by:, note:)
      return false unless identity_member?(by, verification) && note.present?

      verification.with_lock do
        return false unless verification.pre_review?

        verification.assign_attributes(resubmission_note: note, pre_reviewed_at: Time.current)
        verification.reject_document!
        VerificationEvent.record!(verification, :document_rejected, actor: by, note:)
        IdDocumentVault.seal!(verification)
        ResidencyFlow.identity_pre_review_ended!(verification, note:)
      end
      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("document_rejected", verification, actor: by)
      true
    rescue KeyCustody::NotSetUp
      verification.reload
      false
    end

    # "Document OK": the pre-reviewer ends pre-review. The attempt waits for a
    # call time (awaiting_call). The verifier agrees the time with the member
    # by email or Slack, and then records it (schedule_call). When both are in
    # Slack, OpenCallSchedulingDmJob opens a group DM for this.
    #
    # Pre-review ends here, so the image is sealed to the master public key
    # at once and the Lockbox copy is destroyed (IdDocumentVault.seal!).
    # Returns false when key custody is not set up.
    def approve_document(verification, by:)
      return false unless identity_member?(by, verification) && verification.pre_reviewer_id == by.id

      verification.with_lock do
        return false unless verification.pre_review?

        verification.assign_attributes(pre_reviewed_at: Time.current)
        verification.approve_document!
        VerificationEvent.record!(verification, :document_approved, actor: by)
        IdDocumentVault.seal!(verification)
        ResidencyFlow.identity_pre_review_ended!(verification)
      end
      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("document_approved", verification, actor: by)
      OpenCallSchedulingDmJob.perform_later(verification.id)
      true
    rescue KeyCustody::NotSetUp
      verification.reload
      false
    end

    # Records the call time that the verifier agreed with the member. Also
    # moves a call. It does not touch the image: "Document OK" sealed it.
    def schedule_call(verification, by:, at:)
      return false unless identity_member?(by, verification) && at.present? && at.future?

      verification.with_lock do
        return false unless verification.awaiting_call? || verification.call_scheduled?

        verification.assign_attributes(call_scheduled_for: at, call_scheduled_by: by)
        verification.schedule_call!
        VerificationEvent.record!(verification, :call_scheduled, actor: by, at: at.iso8601)
      end
      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("call_scheduled", verification, actor: by, at:)
      true
    end

    # The verifier records the outcome of the live call. by is the verifier.
    #
    # age_consistent and region_consistent are the yes/no attestation that
    # the self-reported age and region do not contradict the ID. No value from
    # the ID is written down, and gender is never checked.
    #
    # identifiers (a VerificationIdentifiers) go to the subscribers of
    # VerificationIdentifiers::EVENT and are then dropped. A pass of a
    # document call needs them, and the legal name and birth date in them
    # must match the member's account (see .account_mismatches).
    #
    # details_mismatch: true is the fail for "the details don't match the
    # account". A fail is always allowed: it needs no attestation and no
    # complete identifiers, and the reason starts with DETAILS_MISMATCH_REASON.
    #
    # residency is a Hash with :us_resident (true or false), :us_state and
    # :evidence_type: the US residency result (see ResidencyFlow). A pass
    # needs it on a document call. nil (only from decide_digital_id): the call
    # gives no result, and the member uses the residency check.
    def decide(verification, by:, outcome:, reason:, age_consistent:, region_consistent:,
               second_verifier: nil, guardian_attended: false, identifiers: nil, details_mismatch: false, residency: {},
               different_person_reason: nil)
      user = verification.user
      if details_mismatch
        return failure(verification, outcome: "must be failed for details that don't match the account") if outcome != "failed"

        reason = [DETAILS_MISMATCH_REASON, reason.presence].compact.join(" ")
        identifiers = nil unless identifiers&.valid?
      end
      errors = decision_errors(verification, user, by:, outcome:, reason:, age_consistent:, region_consistent:,
                                                   second_verifier:, guardian_attended:, identifiers:, details_mismatch:,
                                                   different_person_reason:)
      if outcome == "verified" && residency && !errors.key?(:base)
        errors.merge!(ResidencyFlow.call_errors(verification, us_resident: residency[:us_resident],
                                                              us_state: residency[:us_state], evidence_type: residency[:evidence_type]))
      end
      return failure(verification, errors) if errors.any?

      escalated = false
      Verification.transaction do
        verification.lock!
        unless verification.call_scheduled?
          return failure(verification, base: "The call outcome is already recorded.")
        end

        verification.assign_attributes(
          verifier: by, second_verifier:, guardian_attended:,
          guardian_consent: (user.guardian_consents.granted.order(:granted_at).last if guardian_attended || user.minor?),
          age_consistent:, region_consistent:, decision_reason: reason, decided_at: Time.current
        )
        outcome == "verified" ? verification.mark_verified! : verification.mark_failed!
        VerificationEvent.record!(
          verification, :decided,
          actor: by, outcome:, reason:, verification_method: verification.verification_method,
          document_type: verification.document_type,
          attendees: {
            member_id: user.id, verifier_id: by.id, second_verifier_id: second_verifier&.id,
            guardian_attended:, guardian_consent_id: verification.guardian_consent_id
          },
          age_consistent:, region_consistent:, details_mismatch:
        )
        if residency
          residency_check = ResidencyFlow.record_call!(verification, by:, outcome:, us_resident: residency[:us_resident],
                                                                     us_state: residency[:us_state], evidence_type: residency[:evidence_type])
        end
        if residency_check&.decided?
          VerificationEvent.record!(verification, :residency_recorded, actor: by, us_resident: residency_check.us_resident,
                                                                       evidence_type: residency_check.evidence_type)
        end
        if identifiers
          ActiveSupport::Notifications.instrument(VerificationIdentifiers::EVENT, verification:, outcome:, identifiers:,
                                                                                  different_person_reason: different_person_reason.presence)
        end
        escalated = escalate_if_due(verification)
      end

      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("decided", verification, actor: by, outcome:)
      # The values went to the Knot, so the provider's copy can go.
      DeleteDigitalIdSessionJob.perform_later(verification.id) if verification.digital_id_session_id.present?
      if escalated
        notify_leads_of_escalation(verification)
        NotifyIdentityTeamJob.perform_later("escalated", verification)
      end
      Result.new(verification:, errors: {})
    # The Knot subscriber raises inside the transaction when a pass at the
    # same time took the same document. The pass rolls back, and the verifier
    # gets an error, not a crash.
    rescue KnotLinker::DuplicateAccount
      failure(verification.reload, identifiers: I18n.t("knot.errors.duplicate_account"))
    rescue ActiveRecord::RecordNotUnique
      failure(verification.reload, base: "Another decision changed the same records at the same time. Try again.")
    end

    # The identity team lead decides an escalated case: one more round
    # ("retry_allowed", after the cooldown) or a closed case ("ineligible").
    def resolve_escalation(verification, by:, resolution:, note:)
      return false unless by&.identity_lead && identity_member?(by, verification)
      return false unless Verification::ESCALATION_RESOLUTIONS.include?(resolution) && note.present?

      verification.with_lock do
        return false unless verification.escalation_open?

        verification.update!(escalation_resolution: resolution, escalation_note: note,
                             escalation_resolved_at: Time.current, escalation_resolved_by: by)
        VerificationEvent.record!(verification, :escalation_resolved, actor: by, resolution:, note:)
      end
      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("escalation_resolved", verification, actor: by, resolution: resolution.humanize.downcase)
      true
    end

    # Ends the member's standing pass after a trigger: a birthday change, a
    # legal name change or a blacklist review. A pass has no time limit, so
    # these are the only ways it ends. The attempt stays verified (the call did
    # pass), the reason goes on the attempt and in the audit record, the
    # member's status goes back to needs_submission, and the member is told.
    # Returns true when it ended a pass.
    def require_reverification(user, reason:, actor: nil)
      raise ArgumentError, "unknown reverification reason #{reason}" unless Verification::REVERIFICATION_REASONS.include?(reason.to_s)

      verification = user&.latest_verification
      return false unless verification&.standing_pass?

      verification.with_lock do
        return false unless verification.standing_pass?

        verification.update!(reverification_required_at: Time.current, reverification_reason: reason.to_s)
        VerificationEvent.record!(verification, :reverification_required, actor:, reason: reason.to_s)
      end
      notify_member(verification)
      true
    end

    # Everyone who failed the member before, as the verifier or the second
    # verifier. None of them can verify the member again.
    def excluded_verifier_ids(user)
      return [] if user.nil?

      user.verifications.failed.pluck(:verifier_id, :second_verifier_id).flatten.compact.uniq
    end

    # Failed calls since the lead last allowed a retry.
    def failed_calls_since_reset(user)
      reset_at = user.verifications.where(escalation_resolution: "retry_allowed").maximum(:escalation_resolved_at)
      scope = user.verifications.failed
      scope = scope.where(decided_at: reset_at..) if reset_at
      scope.count
    end

    private

    # The residency result that the ID itself gives: a US license or state ID
    # with a US address shows residency. Any other document gives no result
    # (nil), and the member uses the residency check.
    def residency_from(reading)
      return nil unless reading&.shows_us_residency?

      { us_resident: true, us_state: reading.issuing_region, evidence_type: "id_document" }
    end

    def digital_id_provider_name = DigitalIdProvider.current&.name || "the ID check provider"

    # The provider approved the ID. The attempt goes on to the call only when
    # the reading is complete and the name and the birth date match the
    # account, as on a document call.
    def digital_id_approved(verification, reading)
      user = verification.user
      return false if user.nil?

      needed = reading && [reading.document_type, reading.issuing_country, reading.document_number, reading.legal_name, reading.date_of_birth]
      return close_digital_id(verification, reason: :unreadable) if needed.nil? || needed.any?(&:nil?)
      return close_digital_id(verification, reason: :details_mismatch) if account_mismatches(user, reading).any?

      hold = pass_or_hold(verification, user, reading)
      return true if hold.nil?

      verification.with_lock do
        return false unless verification.digital_id_pending?

        verification.assign_attributes(pre_reviewed_at: Time.current, document_type: reading.document_type, digital_id_hold: hold)
        verification.pass_digital_id!
        VerificationEvent.record!(verification, :digital_id_passed, provider: verification.digital_id_provider,
                                                                    document_type: reading.document_type, waits_for: hold)
      end
      notify_hold(verification)
      # The guardian can finish between the decision above and the save.
      SettleWaitingAttemptsJob.perform_later(verification.id) if guardian_wait_over?(Verification.find(verification.id))
      true
    end

    # Tells the member and the team what the attempt waits for now.
    def notify_hold(verification)
      kind = { "guardian" => "digital_id_waits_for_guardian", "details" => "digital_id_needs_details" }
             .fetch(verification.digital_id_hold, "digital_id_passed")
      # The member has nothing to do for "details": the team does it.
      notify_member(verification) unless verification.digital_id_hold == "details"
      NotifyIdentityTeamJob.perform_later(kind, verification)
    end

    # Runs the decision again for an attempt that waits. Returns nil on a
    # pass, the hold that stays or is new, or :not_waiting. An attempt from
    # before the holds (nil) can pass, but it never gets a hold: the team may
    # be agreeing a call time.
    def settle_waiting(verification, by: nil, reading: nil, **typed)
      return :not_waiting unless verification&.digital_id_call? && verification.awaiting_call?
      return :not_waiting if verification.digital_id_hold == "requested_call"
      return :not_waiting if verification.digital_id_session_id.blank? || verification.digital_id_deleted_at.present?

      user = verification.user
      reading ||= digital_id_reading(verification)
      return :not_waiting if user.nil? || reading.nil? || account_mismatches(user, reading).any?

      hold = pass_or_hold(verification, user, reading, by:, **typed)
      return hold if hold.nil?

      changed = verification.with_lock do
        # A booked call or a verifier's request came first.
        next false if !verification.awaiting_call? || [nil, "requested_call", hold].include?(verification.digital_id_hold)

        verification.update!(digital_id_hold: hold)
        true
      end
      notify_hold(verification) if changed
      hold
    end

    def hold_for_call(verification, hold, from:, reason:, kind:, by: nil)
      verification.with_lock do
        return false unless verification.digital_id_call? && verification.awaiting_call? && from.include?(verification.digital_id_hold)

        verification.update!(digital_id_hold: hold)
        VerificationEvent.record!(verification, :call_requested, actor: by, reason:)
      end
      notify_member(verification)
      NotifyIdentityTeamJob.perform_later(kind, verification, actor: by)
      true
    end

    # The pass with no call. Returns nil on a pass, or what the attempt waits
    # for (Verification::DIGITAL_ID_HOLDS):
    # - "guardian": the member is under 18, and the guardian can still do the
    #   ID check.
    # - "details": the provider did not give the country of birth or the US
    #   state. A verifier types it (by, country_of_birth, issuing_region).
    # - "call": the setting is off, the guardian can't do the check, another
    #   value is missing, or the Knot found a match (the review stays on the
    #   attempt for the verifiers).
    def pass_or_hold(verification, user, reading, by: nil, country_of_birth: nil, issuing_region: nil)
      unless DigitalIdUsage.no_call_for?(user)
        return user.minor? && GuardianIdCheck.enabled? && !GuardianIdCheck.call_needed?(user) ? "guardian" : "call"
      end

      identifiers = digital_id_identifiers(reading, country_of_birth:, issuing_region:)
      missing = identifiers.errors.keys
      return (missing - DETAIL_KEYS).empty? ? "details" : "call" if missing.any?

      passed = false
      Verification.transaction do
        verification.lock!
        next unless verification.digital_id_pending? || (verification.awaiting_call? && verification.digital_id_hold != "requested_call")
        # A match opens the manual review on the attempt, and the call follows.
        next if KnotLinker.pass_errors(verification, identifiers:, second_verifier: nil).any?

        if by
          VerificationEvent.record!(verification, :digital_id_details_given, actor: by,
                                                                             fields: { country_of_birth:, issuing_region: }.compact_blank.keys)
        end
        record_pass_without_call!(verification, user, reading, identifiers)
        passed = true
      end
      return "call" unless passed

      notify_member(verification)
      NotifyIdentityTeamJob.perform_later("digital_id_verified", verification)
      DeleteDigitalIdSessionJob.perform_later(verification.id)
      nil
    rescue KnotLinker::DuplicateAccount, ActiveRecord::RecordNotUnique
      # A pass at the same time took the same document. The call decides.
      verification.reload
      "call"
    end

    def record_pass_without_call!(verification, user, reading, identifiers)
      reason = I18n.t("verification.digital_id.automatic_reason", provider: digital_id_provider_name)
      now = Time.current
      waited = verification.awaiting_call?
      # The consent whose guardian passed the ID check, for a member under 18.
      consent = if user.minor?
                  user.guardian_consents.granted.where.not(id_checked_at: nil).where.not(id: GuardianConsent.needs_review.select(:id))
                      .order(:granted_at).last
                end
      verification.assign_attributes(pre_reviewed_at: verification.pre_reviewed_at || now, document_type: reading.document_type,
                                     age_consistent: true, decision_reason: reason, decided_at: now, guardian_consent: consent,
                                     digital_id_hold: nil)
      verification.verify_digital_id!
      unless waited
        VerificationEvent.record!(verification, :digital_id_passed, provider: verification.digital_id_provider,
                                                                    document_type: reading.document_type)
      end
      VerificationEvent.record!(verification, :decided, outcome: "verified", reason:, automatic: true,
                                                        verification_method: verification.verification_method,
                                                        document_type: reading.document_type, attendees: { member_id: user.id },
                                                        age_consistent: true, guardian_consent_id: consent&.id,
                                                        guardian_id_checked: consent.present?)
      if (residency = residency_from(reading))
        ResidencyFlow.record_call!(verification, by: nil, outcome: "verified", **residency)
        VerificationEvent.record!(verification, :residency_recorded, us_resident: true, evidence_type: "id_document")
      end
      ActiveSupport::Notifications.instrument(VerificationIdentifiers::EVENT, verification:, outcome: "verified", identifiers:,
                                                                              different_person_reason: nil)
    end

    # The provider wants a person to decide in its console. Tell the team one
    # time. The attempt waits.
    def digital_id_in_review(verification)
      return false if verification.events.exists?(kind: "digital_id_in_review")

      VerificationEvent.record!(verification, :digital_id_in_review, provider: verification.digital_id_provider)
      NotifyIdentityTeamJob.perform_later("digital_id_in_review", verification)
      false
    end

    def identity_member?(by, verification) = by&.identity_team && by.id != verification.user_id

    def decision_errors(verification, user, by:, outcome:, reason:, age_consistent:, region_consistent:,
                        second_verifier:, guardian_attended:, identifiers:, details_mismatch: false, different_person_reason: nil)
      errors = {}
      return { base: "The member's account no longer exists." } if user.nil?
      return { base: "Only an identity team member who is not the member can record the outcome." } unless identity_member?(by, verification)
      return { base: "Schedule the call before you record its outcome." } unless verification.call_scheduled?

      bootstrap_error = IdentityGovernance.bootstrap_decision_error(by, user)
      return { base: bootstrap_error } if bootstrap_error

      excluded = excluded_verifier_ids(user)
      errors[:verifier] = "You failed this member before. A different verifier must run this call." if excluded.include?(by.id)
      if second_verifier
        if !second_verifier.identity_team || second_verifier == by || second_verifier.id == user.id
          errors[:second_verifier] = "must be another identity team member"
        elsif excluded.include?(second_verifier.id)
          errors[:second_verifier] = "failed this member before, so they can't verify them again"
        end
      end
      errors[:outcome] = "must be verified or failed" unless OUTCOMES.include?(outcome)
      errors[:reason] = "is required: write what you checked and why you decided" if reason.blank?
      # Nobody asks these on a digital ID call (see decide_digital_id).
      unless details_mismatch || verification.digital_id_session_id.present?
        errors[:age_consistent] = "must be yes or no" if age_consistent.nil?
        errors[:region_consistent] = "must be yes or no" if region_consistent.nil?
      end
      if guardian_attended && !user.guardian_consent_granted?
        errors[:guardian_attended] = "needs a granted guardian consent on file"
      end
      if outcome == "verified"
        errors.merge!(pass_errors(verification, user, age_consistent:, region_consistent:, guardian_attended:,
                                                      identifiers:))
      end
      # The Knot checks a pass only when nothing else stops it. A soft match
      # can only ask for a second verifier: it never fails or blocks.
      if outcome == "verified" && errors.empty?
        errors.merge!(KnotLinker.pass_errors(verification, identifiers:, second_verifier:, different_person_reason:))
      end
      # A fail stores no hashes, so it checks only the basic fields, not the
      # ones the Knot needs (national ID, state, country of birth).
      if identifiers && outcome != "verified"
        identifiers.basic_errors.slice(*VerificationIdentifiers::REQUIRED).each { |key, message| errors[:"identifiers_#{key}"] = message }
      end
      errors
    end

    # A pass needs a consistent age and region, a guardian's consent and a
    # guardian on the call for a minor, and the identifiers from a document.
    def pass_errors(verification, user, age_consistent:, region_consistent:, guardian_attended:, identifiers:)
      errors = {}
      errors[:age_consistent] = "is no: an age mismatch can't pass. Fail the call, or ask the member to fix their birthday first." if age_consistent == false
      errors[:region_consistent] = "is no: a region mismatch can't pass" if region_consistent == false
      errors[:base] = "A member under 18 needs a granted guardian consent before they can pass." if user.guardian_consent_missing?
      if user.minor? && !guardian_attended
        errors[:guardian_attended] = "is required: a parent or guardian must attend the call of a member under 18"
      end
      if verification.identifiers_required?
        if identifiers.nil?
          errors[:identifiers] = "are required for a pass"
        else
          identifiers.errors.each { |key, message| errors[:"identifiers_#{key}"] = message }
          errors.merge!(account_mismatches(user, identifiers)) if identifiers.valid?
        end
      end
      errors
    end

    # The verifier types the legal name and the date of birth from the ID
    # without seeing the account values. A pass needs both to match the
    # account: the name after KnotHasher.normalize_name (case, accents,
    # punctuation and word order do not count), the birth date exactly. The
    # errors say which field differs, never the account value.
    def account_mismatches(user, identifiers)
      errors = {}
      if KnotHasher.normalize_name(identifiers.legal_name) != KnotHasher.normalize_name(user.legal_full_name)
        errors[:identifiers_legal_name] = "does not match the legal name on the member's account"
      end
      if identifiers.date_of_birth != user.birthday
        errors[:identifiers_date_of_birth] = "does not match the birthday on the member's account"
      end
      errors
    end

    # Marks the attempt for the lead when the member has failed too many
    # calls. Returns true when it did.
    def escalate_if_due(verification)
      return false unless verification.failed?

      failed_calls = failed_calls_since_reset(verification.user)
      return false if failed_calls < VerificationSettings.failed_calls_before_escalation

      verification.update!(escalated_at: Time.current)
      VerificationEvent.record!(verification, :escalated, failed_calls:)
      true
    end

    def notify_member(verification)
      return if verification.user.nil?

      VerificationMailer.status_changed(verification).deliver_later
    end

    def notify_leads_of_escalation(verification)
      User.identity_leads.where.not(id: verification.user_id).find_each do |lead|
        VerificationMailer.escalated(verification, lead).deliver_later
      end
    end

    def failure(verification, errors) = Result.new(verification:, errors:)

    # The upload, converted in memory (IdDocumentConverter): HEIC to JPEG,
    # the first page of a PDF to PNG, no metadata. The file name of an upload
    # often holds the member's name (for example "jane_doe_passport.jpg"),
    # and Active Storage keeps the file name in plain text, so the image is
    # stored as "id_document" plus the extension. Raises
    # IdDocumentConverter::Refused.
    def converted_attachable(document)
      if document.respond_to?(:size) && document.size.to_i > VerificationSettings.max_image_size
        raise IdDocumentConverter::Refused, "The file is too large."
      end

      converted = IdDocumentConverter.convert(document)
      { io: converted.io, filename: converted.filename, content_type: converted.content_type, identify: false }
    end

  end
end
