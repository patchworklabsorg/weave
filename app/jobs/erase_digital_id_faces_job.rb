# frozen_string_literal: true

# Deletes the face templates that the provider kept for one person, for the
# duplicate face check (see DigitalIdProvider). The reference is the member's
# Weave ID, or the public id of a guardian's consent. It runs when the
# account is deleted, and when a guardian's consent is revoked or purged.
# session_id: a session that is still at the provider and whose row in Weave
# is going (the consent of a deleted account). The job deletes it first, with
# all its data. Safe to run again.
class EraseDigitalIdFacesJob < ApplicationJob
  queue_as :low

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 8
  discard_on DigitalIdProvider::NotConfigured

  Subject = Struct.new(:digital_id_session_id)

  def perform(reference, session_id: nil)
    provider = DigitalIdProvider.fetch!
    provider.delete(Subject.new(session_id), keep_face_days: nil) if session_id.present?
    provider.erase_faces(reference)
  end

end
