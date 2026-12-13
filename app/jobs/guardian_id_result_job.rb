# frozen_string_literal: true

# Reads the result of a guardian's ID check from the provider
# (GuardianIdCheck.refresh). The provider's webhook starts it. Running it
# twice changes nothing.
class GuardianIdResultJob < ApplicationJob
  queue_as :default

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 5
  discard_on DigitalIdProvider::NotConfigured

  def perform(consent_id)
    consent = GuardianConsent.find_by(id: consent_id)
    GuardianIdCheck.refresh(consent) if consent
  end

end
