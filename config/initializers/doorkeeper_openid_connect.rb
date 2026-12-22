# frozen_string_literal: true

# OpenID Connect provider configuration, layered on top of Doorkeeper.
#
# This is the single source of truth for:
#   * the claims we expose (both in the id_token and at /oauth/userinfo), and
#   * the metadata published at /.well-known/openid-configuration.
#
# Do not hand-maintain a parallel copy of either — the discovery document is
# rendered from this configuration plus Doorkeeper's own scope list.

# Resolves the RSA private key used to sign id_tokens.
#
# Encrypted credentials are the only source. The key is NEVER committed and has
# no environment variable override: an id_token signed by an unexpected key is
# indistinguishable to a client from an id_token signed by an attacker's key, so
# there should be exactly one place it can come from.
#
# Add one per environment with:
#
#   openssl genrsa 2048
#   bin/rails credentials:edit --environment production
#
#   openid_connect:
#     signing_key: |
#       -----BEGIN PRIVATE KEY-----
#       ...
#
# Test is the sole exception, mirroring the throwaway key in lockbox.rb: CI has
# no credential keys at all, so the suite generates an ephemeral one in memory.
module OidcSigningKey
  # RSA modulus size for the generated test key. Real keys are generated out of
  # band by whoever adds them to credentials.
  KEY_SIZE = 2048

  MISSING_KEY_MESSAGE = <<~MSG.squish
    No OIDC signing key configured. Add a PEM-encoded RSA private key to
    encrypted credentials under openid_connect.signing_key — see
    config/initializers/doorkeeper_openid_connect.rb for the exact steps.
  MSG

  class << self
    # Memoized so we pay the PEM parse (and, in test, the keygen) once per
    # process rather than on every id_token we sign.
    def fetch!
      @fetch ||= configured_key || test_key || raise(MISSING_KEY_MESSAGE)
    end

    private

    def configured_key
      Rails.application.credentials.dig(:openid_connect, :signing_key).presence
    end

    # Generated per process and never written to disk, so no key material of any
    # kind exists in the repository or on a CI runner. The suite runs in a
    # single process, so JWKS and the signing path agree on one key.
    def test_key
      return unless Rails.env.test?

      OpenSSL::PKey::RSA.generate(KEY_SIZE).to_pem
    end

  end
end

Doorkeeper::OpenidConnect.configure do
  # The issuer is the stable identity of this provider. It is baked into every
  # id_token as `iss` and clients pin on it, so it must not be derived from the
  # (attacker-controllable) Host header.
  #
  # Production follows APP_HOST (lib/weave.rb) so staging issues id_tokens for
  # its own host. Test uses the Rack::Test default host so the issuer and the
  # request-derived endpoint URLs in the discovery document agree.
  issuer do
    ENV["OIDC_ISSUER"].presence ||
      case Rails.env
      when "production" then Weave.url
      when "test"       then "http://www.example.com"
      else                   "http://localhost:3000"
      end
  end

  # Callable so a missing key raises on first use rather than aborting boot,
  # which would break `zeitwerk:check`, asset precompilation and anything else
  # that only needs the app to load.
  signing_key -> { OidcSigningKey.fetch! }

  signing_algorithm :rs256

  subject_types_supported [:public]

  # `protocol` is used to build the absolute endpoint URLs in the discovery
  # document. Local environments are served over plain HTTP.
  protocol { Rails.env.local? ? :http : :https }

  resource_owner_from_access_token do |access_token|
    User.find_by(id: access_token.resource_owner_id)
  end

  # See OauthScope::SUBJECT.
  subject(&OauthScope::SUBJECT)

  # The `auth_time` claim: when the person proved who they are in the session
  # that authorized the app (saved on the grant, see doorkeeper.rb). Another
  # session of the same user does not count, so a client can rely on it. The
  # claim is left out for tokens from before Weave saved the time.
  auth_time_from_access_token(&:authenticated_at)

  # What `max_age` is checked against: this browser's session only, so a fresh
  # sign-in on another device does not count.
  auth_time_from_session do |session, _request|
    SessionAuthenticator.new(session).authenticated_at
  end

  # `prompt=login`, and `max_age` when the session is older: the person proves
  # who they are at /step_up, then the authorize request continues. An admin
  # who impersonates the user cannot do that, so the client gets
  # `login_required` (the gem raises it when this block does not redirect).
  reauthenticate_resource_owner do |_resource_owner, return_to|
    next if session[:admin_id].present?

    redirect_to step_up_path(action_type: :oidc_reauth, return_to: OidcReauthentication.satisfied_path(return_to))
  end

  # The claims come from the scope registry (lib/oauth_scope.rb), which is also
  # what the consent page shows. Everything registered here is advertised in
  # `claims_supported` on the discovery document. The gem omits nil claims.
  claims do
    OauthScope.each_claim do |name, scopes, value|
      normal_claim name, scope: scopes, response: [:id_token, :user_info] do |user, _scopes, access_token|
        value.call(user, access_token&.application)
      end
    end
  end
end

# Back-Channel Logout in the discovery document (see docs/SESSION_REVOKERS.md).
Rails.application.config.to_prepare do
  Doorkeeper::OpenidConnect::DiscoveryController.prepend(BackchannelLogoutMetadata)
end
