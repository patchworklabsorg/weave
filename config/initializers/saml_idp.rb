# frozen_string_literal: true

# Weave as a SAML 2.0 identity provider (see docs/SAML.md): the signing key and
# the settings of the saml_idp gem.

# Resolves the key pair that signs SAML responses, and the certificates that
# the IdP metadata lists.
#
# Encrypted credentials are the only source, for the same reason as
# OidcSigningKey: a service provider can't tell a response signed with an
# unexpected key from a forged one. docs/SAML.md has the steps to make a pair
# and to replace it:
#
#   saml:
#     signing_key: <PEM RSA private key>
#     certificate: <PEM certificate for that key>
#     next_signing_key: <only during a rotation>
#     next_certificate: <only during a rotation>
#
# Test generates a pair in memory, so no key material is in the repository.
module SamlSigningKey
  class MissingKey < StandardError; end
  class Mismatch < StandardError; end

  Pair = Data.define(:key, :certificate)

  KEY_SIZE = 2048

  class << self
    # Memoized for the life of the process, like OidcSigningKey.
    def current
      @current ||= pair(:signing_key, :certificate) || test_pair ||
                   raise(MissingKey, "No SAML signing key configured. Add saml.signing_key and saml.certificate to encrypted " \
                                     "credentials. docs/SAML.md has the steps.")
    end

    # The pair that signs after the next deploy of a rotation, or nil.
    def next_pair
      return @next_pair if defined?(@next_pair)

      @next_pair = pair(:next_signing_key, :next_certificate)
    end

    # What the IdP metadata lists. Each service provider must trust the next
    # certificate before Weave signs with it.
    def published_certificates = [current, next_pair].compact.map(&:certificate)

    private

    def pair(key_name, certificate_name)
      key_pem, certificate_pem = [key_name, certificate_name].map { |name| Rails.application.credentials.dig(:saml, name).presence }
      return if key_pem.nil? && certificate_pem.nil?
      # Not MissingKey: that means "SAML is not set up", and is not reported.
      raise Mismatch, "Credentials must have both saml.#{key_name} and saml.#{certificate_name}." if key_pem.nil? || certificate_pem.nil?

      key = OpenSSL::PKey::RSA.new(key_pem)
      certificate = OpenSSL::X509::Certificate.new(certificate_pem)
      return Pair.new(key:, certificate:) if certificate.check_private_key(key)

      raise Mismatch, "saml.#{certificate_name} is not the certificate of saml.#{key_name}."
    end

    def test_pair
      return unless Rails.env.test?

      key = OpenSSL::PKey::RSA.generate(KEY_SIZE)
      certificate = OpenSSL::X509::Certificate.new
      certificate.version = 2
      certificate.serial = 1
      certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse("/CN=Weave SAML test")
      certificate.public_key = key.public_key
      certificate.not_before = 1.day.ago
      certificate.not_after = 1.year.from_now
      Pair.new(key:, certificate: certificate.sign(key, OpenSSL::Digest.new("SHA256")))
    end

  end
end

SamlIdp.configure do |config|
  # Procs, so nothing reads the key before the first signature. The gem signs
  # with its own public sample key when these are not set.
  config.x509_certificate = -> { SamlSigningKey.current.certificate.to_pem }
  config.secret_key = -> { SamlSigningKey.current.key.to_pem }
  config.algorithm = :sha256

  config.base_saml_location = "#{Weave.oauth_base_url}/saml"
  config.entity_id = "#{Weave.oauth_base_url}/saml/metadata"
  config.single_service_post_location = "#{Weave.oauth_base_url}/saml/sso"
  config.single_service_redirect_location = config.single_service_post_location

  # The Weave ID, the same value as the OIDC `sub`. It never changes.
  config.name_id.formats = { persistent: ->(user) { user.p_id } }
end
