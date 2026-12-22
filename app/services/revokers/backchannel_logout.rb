# frozen_string_literal: true

module Revokers
  # OpenID Connect Back-Channel Logout 1.0: a logout token, signed with the
  # same key as the ID tokens, so the app needs no shared secret (see
  # docs/SESSION_REVOKERS.md).
  module BackchannelLogout
    EVENT = "http://schemas.openid.net/event/backchannel-logout"
    LIFETIME = 2.minutes

    class << self
      def request(call)
        { headers: { "Content-Type" => "application/x-www-form-urlencoded" },
          body: URI.encode_www_form(logout_token: logout_token(call))
}
      end

      private

      # No `sid`: Weave does not know the app's sessions, so the app must end
      # every session of the `sub`. The `jti` is new for each attempt. A
      # receiver may refuse a `jti` it saw, and then a retry after a lost
      # answer would never succeed.
      def logout_token(call)
        application = call.revoker.application
        now = Time.current.to_i
        claims = {
          iss: Doorkeeper::OpenidConnect.resolve_issuer(application:), aud: application.uid, sub: call.subject,
          iat: now, exp: now + LIFETIME.to_i, jti: SecureRandom.uuid, events: { EVENT => {} }
        }
        key = Doorkeeper::OpenidConnect.signing_key
        JWT.encode(claims, key.keypair, Doorkeeper::OpenidConnect.signing_algorithm.to_s, { typ: "logout+jwt", kid: key.kid })
      end

    end
  end
end
