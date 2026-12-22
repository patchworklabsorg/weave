# frozen_string_literal: true

# Who made an OAuth app. Included into Doorkeeper::Application by
# config/initializers/oauth_application_public_id.rb.
#
# - internal: made by a Weave admin. Its scopes are up to the admin.
# - third_party: made by a member. It has only the scopes in
#   OauthAppScopes::THIRD_PARTY, on every path that saves it, and the consent
#   page says that Patchwork Labs did not make it.
#
# A third-party app must list its scopes: Doorkeeper checks an app with an
# empty scopes field against every server scope, `admin` included.
module OauthApplicationTrust
  extend ActiveSupport::Concern

  # Not an enum: this module is included again when the code reloads, and an
  # enum can't be defined twice.
  TRUST_LEVELS = %w[internal third_party].freeze

  included do
    validates :trust_level, inclusion: { in: TRUST_LEVELS }
    validate :third_party_scopes_allowed, if: :third_party?
    validate :third_party_redirect_uris_safe, if: :third_party?
  end

  # Anything that is not "internal" gets the limits, so a bad value fails
  # closed.
  def third_party? = trust_level != "internal"

  # A plain host name. URI.parse also takes "a;b.example" and "*", which would
  # break or widen the form-action policy (OauthClientRedirectOrigins).
  HOST = /\A[a-z0-9_-]+(\.[a-z0-9_-]+)*\z/i

  # http on the developer's own machine (RFC 8252, section 7.3).
  def self.loopback?(uri) = uri.scheme == "http" && %w[localhost 127.0.0.1 [::1]].include?(uri.host)

  private

  def third_party_scopes_allowed
    listed = scopes.to_a
    return errors.add(:scopes, "must have at least one scope") if listed.empty?

    refused = OauthAppScopes.refused_for_third_party(listed)
    errors.add(:scopes, "can't include #{refused.to_sentence} on a third-party app") if refused.any?
  end

  # https, http on loopback, or an app's own scheme in reverse-domain form
  # (com.example.app:/callback).
  def third_party_redirect_uris_safe
    bad = redirect_uri.to_s.split.reject { |value| safe_redirect_uri?(value) }
    errors.add(:redirect_uri, "must use https, http://localhost, or a scheme such as com.example.app") if bad.any?
  end

  def safe_redirect_uri?(value)
    uri = URI.parse(value)
    return HOST.match?(uri.host.to_s) if uri.scheme == "https"

    OauthApplicationTrust.loopback?(uri) || (uri.scheme.to_s.include?(".") && uri.opaque.nil?)
  rescue URI::InvalidURIError
    false
  end

end
