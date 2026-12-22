# frozen_string_literal: true

# Warns the owners 60 and 14 days before a SAML signing certificate expires.
# Each service provider stores the certificate, so a rotation takes weeks (see
# docs/SAML.md). The job keeps no state: a missed run loses one of the two
# warnings.
class SamlCertificateExpiryJob < ApplicationJob
  queue_as :low

  WARNING_DAYS = [60, 14].freeze

  def perform
    SamlSigningKey.published_certificates.each do |certificate|
      days = (certificate.not_after.utc.to_date - Date.current).to_i
      next unless WARNING_DAYS.include?(days)

      User.owner.find_each { |owner| AdminMailer.saml_certificate_expiring(owner, certificate.not_after, days).deliver_later }
    end
  rescue SamlSigningKey::MissingKey
    # This deployment does not use SAML yet.
  end

end
