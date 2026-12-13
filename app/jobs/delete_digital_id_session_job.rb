# frozen_string_literal: true

# Deletes the session of a digital ID check at the provider, with all its
# data (images, selfie, values). It runs when the attempt is decided or
# closed, and when the account is deleted, so the provider keeps the ID no
# longer than Weave needs it. PurgeVerificationDocumentsJob starts it again
# for a closed attempt that still has a session. For a live account, the
# provider keeps a face template for the duplicate face check (see
# DigitalIdProvider). For a deleted account, it keeps nothing.
class DeleteDigitalIdSessionJob < ApplicationJob
  queue_as :low

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 8
  discard_on DigitalIdProvider::NotConfigured

  # keep_face false: the account is going, so the provider keeps nothing.
  # The deletion pipeline says so itself, because this job can run before
  # the pipeline's own changes are visible.
  def perform(verification_id, keep_face: true)
    verification = Verification.find_by(id: verification_id)
    return if verification.nil? || verification.digital_id_session_id.blank? || verification.digital_id_deleted_at.present?
    # An open attempt of a live account still needs the session.
    return if verification.in_progress? && verification.user_id.present?

    DigitalIdProvider.delete_session(verification, keep_face: keep_face && verification.user_id.present? && verification.account_deleted_at.nil?)
    verification.update!(digital_id_deleted_at: Time.current)
    VerificationEvent.record!(verification, :digital_id_deleted, provider: verification.digital_id_provider)
  end

end
