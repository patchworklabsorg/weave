# frozen_string_literal: true

module Webhooks
  # Didit calls this when the status of a session changes (see
  # DigitalIdProvider::Didit). The webhook is only a signal: Weave reads the
  # decision from Didit's API in DigitalIdResultJob, and never from this body.
  class DiditController < ApplicationController
    skip_before_action :verify_authenticity_token
    skip_before_action :authenticate_user!

    def create
      raw = request.raw_post
      valid = DigitalIdProvider::Didit.valid_webhook?(raw, signature: request.headers["X-Signature"],
                                                           signature_v2: request.headers["X-Signature-V2"],
                                                           timestamp: request.headers["X-Timestamp"])
      return head :unauthorized unless valid

      session_id = JSON.parse(raw)["session_id"].to_s
      verification = Verification.find_by(digital_id_provider: "didit", digital_id_session_id: session_id) if session_id.present?
      DigitalIdResultJob.perform_later(verification.id) if verification
      # The session of a guardian's ID check (see GuardianIdCheck).
      consent = GuardianConsent.find_by(digital_id_provider: "didit", digital_id_session_id: session_id) if session_id.present? && !verification
      GuardianIdResultJob.perform_later(consent.id) if consent
      # Didit takes from the balance when a part of a check finishes.
      DigitalIdUsageJob.set(wait: 1.minute).perform_later if verification || consent
      head :ok
    rescue JSON::ParserError
      head :bad_request
    end

  end
end
