# frozen_string_literal: true

require Rails.root.join("lib/oauth_scope").to_s

Doorkeeper.configure do
  # Change the ORM that doorkeeper will use (requires ORM extensions installed).
  # Check the list of supported ORMs here: https://github.com/doorkeeper-gem/doorkeeper#orms
  orm :active_record

  # This block will be called to check whether the resource owner is authenticated or not.
  #
  # It runs in Doorkeeper's controllers, which don't inherit from
  # ApplicationController, so it has to ask SessionAuthenticator itself. That
  # applies exactly the checks every other page gets: a live session record, and
  # an account that is unlocked and active. `can_authenticate?` on the resource
  # owner is on top of that, for an admin impersonating someone who has since
  # been locked: tokens are never issued for an account that can't sign in.
  resource_owner_authenticator do
    authenticator = SessionAuthenticator.new(session)
    current_user = authenticator.user

    if current_user&.email_verified? && current_user.can_authenticate?
      if authenticator.two_factor_setup_due?
        # The page after the setup sends them back here. Not for a silent
        # request (prompt=none), and not for one too long for the session,
        # which is a 4 KB cookie.
        if request.get? && params[:prompt] != "none" && request.fullpath.bytesize <= 1500
          session.delete(ReturnAfterSignIn::SESSION_KEY)
          session[:oauth_client_id] = params[:client_id] if params[:client_id]
          session[:oauth_return_to] = request.fullpath
        end
        redirect_to "/profile/two_factor"
      else
        current_user
      end
    else
      # A cookie that still names a user who no longer authenticates (locked,
      # suspended, signed out elsewhere, expired) is reset here, the same way
      # ApplicationController does. Otherwise the sign-in page resets it on its
      # first look and takes the OAuth context stored below with it, and the
      # flow never resumes after signing in.
      reset_session if session[:user_id].present? && current_user.nil?

      # Store the client_id in session for the OAuth login page, and remember
      # the authorize request itself so signing in can resume it. Almost
      # everyone signs in with a magic link, which means leaving for an email
      # client and coming back on a fresh request — without this the return
      # lands on the dashboard, the authorize request is gone, and the client
      # waits for a callback that will never arrive.
      session[:oauth_client_id] = params[:client_id] if params[:client_id]
      session[:oauth_return_to] = request.fullpath
      redirect_to "/oauth/login?#{{ client_id: params[:client_id] }.to_query}"
    end
  end

  # If you didn't skip applications controller from Doorkeeper routes in your application routes.rb
  # file then you need to declare this block in order to restrict access to the web interface for
  # adding oauth authorized applications. In other case it will return 403 Forbidden response
  # every time somebody will try to access the admin web interface.
  #
  admin_authenticator do
    authenticator = SessionAuthenticator.new(session)
    current_user = authenticator.user

    if current_user&.email_verified? && current_user.admin? && !authenticator.two_factor_setup_due?
      current_user
    else
      redirect_to "/login"
    end
  end

  # Weave does not use api_only mode: the OAuth flow needs its consent screens.

  # Access token expiration time (default: 2 hours).
  # If you set this to `nil` Doorkeeper will not expire the token and omit expires_in in response.
  # It is RECOMMENDED to set expiration time explicitly.
  # Prefer access_token_expires_in 100.years or similar,
  # which would be functionally equivalent and avoid the risk of unexpected behavior by callers.
  #
  access_token_expires_in 2.hours

  # Require non-confidential clients to use PKCE when using an authorization code
  # to obtain an access_token (disabled by default)
  #
  # Enabled: our RFC 8414 discovery document advertises S256, so PKCE must be
  # enforced. Requires the code_challenge / code_challenge_method columns on
  # oauth_access_grants (see AddPkceToOauthAccessGrants migration).
  force_pkce

  # Hash access and refresh tokens before persisting them.
  # This will disable the possibility to use +reuse_access_token+
  # since plain values can no longer be retrieved.
  #
  # Note: If you are already a user of doorkeeper and have existing tokens
  # in your installation, they will be invalid without adding 'fallback: :plain'.
  #
  # Enabled: access/refresh token secrets are stored hashed (SHA256) so a
  # database leak does not expose usable bearer tokens.
  # NOTE: any tokens issued before this was enabled remain stored in plaintext
  # and must be rotated (re-issued); they will not validate against the hash.
  hash_token_secrets

  # Hash application secrets before persisting them.
  #
  # Enabled: OAuth application (client) secrets are stored hashed (SHA256).
  # NOTE: existing plaintext application secrets must be rotated after enabling
  # this, as they will no longer validate against the stored hash.
  hash_application_secrets

  # Issue a refresh token with each access token (disabled by default).
  use_refresh_token

  # Define access token scopes for your provider
  # For more information go to
  # https://doorkeeper.gitbook.io/guides/ruby-on-rails/scopes
  #
  # `openid` is what turns an authorization request into an OpenID Connect
  # request: doorkeeper-openid_connect only adds an `id_token` to the token
  # response when the granted scopes include it. It has to be registered here or
  # requesting it fails with invalid_scope, which is exactly the bug our
  # discovery document used to advertise its way into. It is optional (not
  # default) so plain OAuth clients keep getting plain OAuth tokens.
  #
  # The scopes come from lib/oauth_scope.rb. Every one is published in
  # `scopes_supported` on both discovery documents. App scopes are for an app's
  # own `client_credentials` token, not for a user.
  user_scopes = OauthScope.user_scopes.map(&:name)
  app_scopes = OauthScope.app_scopes.map(&:name)

  default_scopes :profile
  optional_scopes(*(user_scopes - [:profile]), *app_scopes)

  # A user can't consent to an app scope, so the authorization endpoint gives
  # `invalid_scope` for one. The other grant types are not limited:
  # `client_credentials` asks for app scopes, and a refresh keeps the scopes of
  # its token.
  scopes_by_grant_type authorization_code: user_scopes

  # Forces the usage of the HTTPS protocol in non-native redirect uris (enabled
  # by default in non-development environments). OAuth2 delegates security in
  # communication to the HTTPS protocol so it is wise to keep this enabled.
  #
  # A developer runs an app on their own machine first, so http on loopback is
  # allowed.
  force_ssl_in_redirect_uri { |uri| !Rails.env.development? && !OauthApplicationTrust.loopback?(uri) }

  # Only a SAML app has no redirect URI (see OauthApplicationSaml).
  allow_blank_redirect_uri { |_grant_flows, application| application.saml? }

  # Weave adds `patch`: the slug of the patch the token's app belongs to (see
  # OauthApplicationPatchLink), for an app token (client_credentials, no
  # user) of an app linked to a patch. A resource server such as Quilt reads
  # it to tell which patch the calling app belongs to. Left out otherwise.
  custom_introspection_response do |token, _context|
    slug = token.resource_owner_id.nil? ? token.application&.patch&.slug : nil
    slug ? { patch: slug } : {}
  end

  # A SAML app gets no OAuth flow: the authorize endpoint and
  # client_credentials refuse it (see OauthApplicationSaml). It never has a
  # code or a refresh token, so those grants fail with invalid_grant.
  allow_grant_flow_for_client { |_grant_flow, application| !application&.saml? }

  # Refuse to hand out tokens (code exchange or refresh) for an account that can
  # no longer sign in, or that may no longer use this app (see AppAccess).
  # Locking, suspending or deactivating already revokes the account's tokens
  # and codes (User#revoke_oauth_access!), but only through model callbacks;
  # this is the backstop for changes that bypassed them. It is also what stops
  # a refresh token once its user loses access to a restricted app.
  # Doorkeeper calls this after it has created the new token, so that token is
  # revoked before the refusal (nobody has seen it: it's stored hashed).
  before_successful_strategy_response do |request|
    token = request.try(:access_token)
    next if token.nil?

    # The sign-in time of the session that authorized the app, for auth_time.
    source = request.try(:grant) || request.try(:refresh_token)
    token.update!(authenticated_at: source.authenticated_at) if source&.authenticated_at

    # An app scope needs an explicit allowance on the app (see docs/OAUTH.md).
    # Doorkeeper checks a requested scope against the app's scopes only when
    # the app has some: an app with an empty scopes field is checked against
    # the server scopes, which would let it mint a `quilt` or `stash` token
    # that a resource server then trusts.
    if token.resource_owner_id.nil?
      asked = token.scopes.to_a & app_scopes.map(&:to_s)
      allowed = token.application&.scopes
      unless asked.all? { |scope| allowed&.exists?(scope) }
        token.revoke
        raise Doorkeeper::Errors::InvalidScope, Doorkeeper::OAuth::ErrorResponse.new(name: :invalid_scope)
      end
    end

    next if AppAccess.token_usable?(token)

    token.revoke
    raise Doorkeeper::Errors::InvalidGrantReuse
  end

  # Note which app the member signed in to (see AppSignIn). The member has a
  # valid token at this point, so a failure here must not refuse it. The
  # savepoint keeps a database error out of an outer transaction.
  after_successful_strategy_response do |request, _response|
    token = request.try(:access_token)
    refresh = request.is_a?(Doorkeeper::OAuth::RefreshTokenRequest)
    AppSignIn.transaction(requires_new: true) { AppSignIn.record!(token, refresh:) } if token
  rescue => e
    Rails.logger.error("Could not record an app sign-in: #{e.class} application_id=#{token&.application_id}")
    Rails.error.report(e, handled: true)
  end

  after_successful_authorization do |controller, context|
    # The token endpoint runs this hook too, without a grant or a session.
    grant = context.auth.try(:auth)&.token
    grant&.update!(authenticated_at: SessionAuthenticator.new(controller.session).authenticated_at)
  end

  # Weave keeps Doorkeeper's default rule (an app introspects only its own
  # tokens) and adds one case for resource servers such as Quilt: a client that
  # authenticates with its credentials, and whose app is allowed the
  # `introspect` scope, may introspect another app's token when that token has
  # no user. A user's token stays private to the app it was issued to.
  allow_token_introspection do |token, authorized_client, authorized_token|
    if authorized_token
      authorized_token.application == token&.application
    elsif token&.application
      authorized_client == token.application ||
        (token.resource_owner_id.nil? && authorized_client&.scopes&.exists?("introspect"))
    else
      true
    end
  end
end
