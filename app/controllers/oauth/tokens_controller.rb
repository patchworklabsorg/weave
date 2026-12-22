# frozen_string_literal: true

module Oauth
  # Doorkeeper's token endpoints, with one change to introspection: a token
  # whose user can no longer sign in, or may no longer use the app it was
  # issued to (see AppAccess), is reported as `{"active": false}`.
  #
  # Doorkeeper decides `active` from the token row alone (not expired, not
  # revoked). Revocation follows account and access changes through
  # callbacks, so this is the backstop for any change that skipped them.
  # RFC 7662 section 2.2 says an inactive token gets `active: false` and
  # nothing else, so the reason is not given.
  #
  # It also refuses a SAML app (see OauthApplicationSaml) at introspection and
  # revocation. The token endpoint refuses it through allow_grant_flow_for_client.
  class TokensController < Doorkeeper::TokensController
    before_action :refuse_saml_client, only: [:introspect, :revoke] # rubocop:disable Rails/LexicallyScopedActionFilter -- Doorkeeper defines revoke

    def introspect
      introspection = Doorkeeper::OAuth::TokenIntrospection.new(server, token)

      if introspection.authorized? && token&.accessible? && !AppAccess.token_usable?(token)
        render json: { active: false }, status: :ok
      else
        super
      end
    end

    private

    def refuse_saml_client
      render json: revocation_error_response, status: :forbidden if server.client&.application&.saml?
    end

  end
end
