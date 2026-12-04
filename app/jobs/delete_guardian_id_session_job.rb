# frozen_string_literal: true

# Deletes the session of a guardian's ID check at the provider, with all its
# data (images, selfie, values, face template). It runs when the result is
# recorded. PurgeGuardianConsentsJob starts it again for a session that is
# still there: a check with no result after KEEP_OPEN, or a consent that no
# longer stands.
class DeleteGuardianIdSessionJob < ApplicationJob
  KEEP_OPEN = 7.days

  queue_as :low

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 8
  discard_on DigitalIdProvider::NotConfigured

  def perform(consent_id)
    consent = GuardianConsent.find_by(id: consent_id)
    return if consent.nil? || consent.digital_id_session_id.blank? || consent.digital_id_deleted_at.present?
    # The guardian can still finish a check that they started this week.
    return if consent.granted? && consent.id_check_open? && consent.digital_id_started_at&.after?(KEEP_OPEN.ago)

    DigitalIdProvider.fetch!.delete(consent)
    consent.update!(digital_id_deleted_at: Time.current)
  end

end
