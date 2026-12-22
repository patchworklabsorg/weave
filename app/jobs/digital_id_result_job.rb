# frozen_string_literal: true

# Reads the result of a digital ID check from the provider and moves the
# attempt (VerificationFlow.refresh_digital_id). The provider's webhook starts
# it. Running it twice changes nothing.
class DigitalIdResultJob < ApplicationJob
  queue_as :default

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 5
  discard_on DigitalIdProvider::NotConfigured

  def perform(verification_id)
    verification = Verification.find_by(id: verification_id)
    VerificationFlow.refresh_digital_id(verification) if verification
  end

end
