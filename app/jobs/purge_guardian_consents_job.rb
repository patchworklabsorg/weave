# frozen_string_literal: true

# Deletes guardian consents past their retention period (see
# GuardianConsent.purgeable). The privacy policy promises these periods.
#
# It also deletes the PaperTrail versions of each consent, because they hold
# copies of the encrypted guardian name, email and signature. It uses
# delete_all, so the deletion itself leaves no version with a copy. Running it
# twice deletes nothing new.
#
# A consent with a session of an ID check at the provider waits until the
# session is deleted there (DeleteGuardianIdSessionJob), which this job starts.
class PurgeGuardianConsentsJob < ApplicationJob
  queue_as :low

  def perform
    sessions = GuardianConsent.where.not(digital_id_session_id: nil).where(digital_id_deleted_at: nil)
    sessions.ids.each { |id| DeleteGuardianIdSessionJob.perform_later(id) }

    ids = GuardianConsent.purgeable.ids - sessions.ids
    return if ids.empty?

    # The provider's face template of a guardian who did the ID check.
    GuardianConsent.where(id: ids).where.not(digital_id_provider: nil).find_each do |consent|
      EraseDigitalIdFacesJob.perform_later(consent.public_id)
    end
    GuardianConsent.transaction do
      PaperTrail::Version.where(item_type: "GuardianConsent", item_id: ids).delete_all
      GuardianConsent.where(id: ids).delete_all
    end
    Rails.logger.info("Purged #{ids.size} guardian consents past their retention period")
  end

end
