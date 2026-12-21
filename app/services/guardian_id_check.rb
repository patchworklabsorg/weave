# frozen_string_literal: true

# The ID check of a parent or guardian (see GuardianConsent and
# DigitalIdProvider). After the consent, the guardian can show an ID to the
# digital ID provider from the consent page. With a pass, the member needs no
# verification call (digital_id.no_call_for_minors in
# config/kyc/verification.yml). It is the normal step after the consent. A
# guardian who can't or does not want to do it joins a call with the member
# (choose_call), so the check stays the guardian's choice.
#
#   guardian consents -> "Confirm who you are" -> the provider's page
#   -> the provider's webhook, or the guardian's return -> refresh
#   -> passed: id_checked_at is set, and a member's attempt that waits for a
#      call passes (VerificationFlow.pass_waiting_digital_id)
#
# A pass means: the provider approved the ID and the face, the person is 18
# or older, and the name on the ID has the name signed on the consent. It
# does not show that this adult is the member's parent or guardian. Nothing
# in an ID shows that.
#
# Weave keeps the result and the time of a pass. It reads the name and the
# date of birth from the provider one time to compare them, and never stores
# them. The session at the provider is deleted when the result is recorded
# (DeleteGuardianIdSessionJob).
module GuardianIdCheck
  RESULTS = %w[passed declined expired unreadable under_18 name_mismatch].freeze
  ADULT_AGE = 18
  # Each check costs money, so a guardian gets a few tries for one consent.
  MAX_CHECKS = 3

  class << self
    def enabled? = DigitalIdUsage.config.fetch(:no_call_for_minors)

    # The guardian of this member can't do the check, or chose the call: the
    # consent was given offline (there is no page), every try is used up, or
    # the guardian said so. No consent yet: the check can still come.
    def call_needed?(user)
      consent = user.guardian_consents.granted.order(:granted_at).last
      return false if consent.nil?

      consent.offline? || consent.call_preferred_at.present? || (consent.digital_id_checks >= MAX_CHECKS && !consent.id_check_open?)
    end

    # The consent page offers the call in place of the check.
    def call_offered?(consent)
      enabled? && consent&.granted? && !consent.id_checked? && !consent.offline? && consent.call_preferred_at.nil? &&
        consent.user&.minor? == true
    end

    # The guardian wants a call. They can still do the check later: a pass
    # then counts, unless a call is booked.
    def choose_call(consent)
      return false unless call_offered?(consent)

      consent.update!(call_preferred_at: Time.current)
      VerificationFlow.guardian_needs_call(consent.user)
      true
    end

    # The consent page shows the check: the consent stands, the member is
    # under 18 and has the digital ID path, and no check passed yet.
    def offered?(consent)
      user = consent&.user
      return false unless enabled? && consent&.granted? && !consent.id_checked? && user&.minor?
      return false if consent.offline? || consent.needs_review? || (consent.digital_id_checks >= MAX_CHECKS && !consent.id_check_open?)

      DigitalIdProvider.available_to?(user)
    end

    # Opens the provider's check, the first time or again. Returns the URL
    # that the guardian opens, or nil when the provider can't be reached. A
    # session from before is deleted at the provider.
    def start(consent, return_url:)
      return nil unless offered?(consent)

      provider = DigitalIdProvider.fetch!
      return nil if consent.digital_id_checks >= MAX_CHECKS

      before = [consent.digital_id_session_id, consent.digital_id_checks]
      DigitalIdProvider.delete_session(consent) if consent.digital_id_session_id.present? && consent.digital_id_deleted_at.nil?
      session = provider.start(consent, return_url:)
      won = consent.with_lock do
        # A second start at the same time (a double click) got here first.
        next false unless [consent.digital_id_session_id, consent.digital_id_checks] == before && consent.digital_id_checks < MAX_CHECKS

        consent.update!(digital_id_provider: provider.key, digital_id_session_id: session.id, digital_id_started_at: Time.current,
                        digital_id_checks: consent.digital_id_checks + 1, digital_id_deleted_at: nil, id_check_result: nil)
        true
      end
      unless won
        DigitalIdProvider.discard_session(session.id)
        return nil
      end

      DigitalIdUsageJob.perform_later
      session.url
    rescue DigitalIdProvider::Error => e
      Rails.logger.error("Guardian ID check not started for #{consent.public_id}: #{e.message}")
      # The provider refuses a start when the credit is used up.
      DigitalIdUsageJob.perform_later
      nil
    end

    # Reads the state of the check from the provider and records the result.
    # Safe to call again and again. Returns true when a result was recorded.
    # Raises DigitalIdProvider::Error when the provider can't be read.
    def refresh(consent)
      return false unless consent&.granted? && consent.id_check_open?

      check = DigitalIdProvider.fetch!.check(consent)
      case check.state
      when :approved then finish(consent, result_for(consent, check.reading))
      when :declined, :expired then finish(consent, check.state.to_s)
      when :review then note_review(consent)
      else false # pending: the result comes later
      end
    end

    private

    # The provider put the check in its own review, for example because the
    # face is the face of another person that it knows. The team hears about
    # it one time, in the thread of the member. The result comes later.
    def note_review(consent)
      attempt = consent.user&.latest_verification
      key = "guardian_id_review:#{consent.digital_id_session_id}"
      return false if attempt.nil? || Rails.cache.exist?(key)

      NotifyIdentityTeamJob.perform_later("guardian_id_in_review", attempt)
      Rails.cache.write(key, true, expires_in: 30.days)
      false
    end

    def result_for(consent, reading)
      return "unreadable" if reading.nil? || reading.legal_name.blank? || reading.date_of_birth.nil?
      return "under_18" if reading.date_of_birth > ADULT_AGE.years.ago.to_date
      return "name_mismatch" unless name_on_id?(reading.legal_name, consent.signed_name)

      "passed"
    end

    # The signed name has two words or more, and each one is on the ID. The
    # ID can have more (a middle name). Case, accents and word order do not
    # count (KnotHasher.normalize_name).
    def name_on_id?(id_name, signed_name)
      signed = KnotHasher.normalize_name(signed_name).split
      signed.size >= 2 && (signed - KnotHasher.normalize_name(id_name).split).empty?
    end

    def finish(consent, result)
      recorded = consent.with_lock do
        next false unless consent.granted? && consent.id_check_open?

        consent.update!(id_check_result: result, id_checked_at: (Time.current if result == "passed"))
        true
      end
      return false unless recorded

      DeleteGuardianIdSessionJob.perform_later(consent.id)
      if result == "passed"
        pass_waiting_attempt(consent)
      elsif call_needed?(consent.user)
        VerificationFlow.guardian_needs_call(consent.user)
      end
      true
    end

    # The member passed the provider's check before the guardian did, so the
    # attempt waits for a call that it no longer needs.
    def pass_waiting_attempt(consent)
      VerificationFlow.pass_waiting_digital_id(consent.user&.latest_verification)
    rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured => e
      Rails.logger.warn("Waiting attempt not read after the guardian ID check of #{consent.public_id}: #{e.message}")
      false
    end

  end
end
