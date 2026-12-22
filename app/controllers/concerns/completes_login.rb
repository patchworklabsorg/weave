# frozen_string_literal: true

# The end of every sign-in: a verified factor becomes a LoginAttempt, and an
# attempt with enough factors becomes a session. AuthController verifies the
# first factor and LoginAttemptsController the second.
module CompletesLogin
  extend ActiveSupport::Concern

  include OauthClientRedirectOrigins

  ATTEMPT_COOKIE = :login_attempt

  included do
    # Signing in while an OAuth authorization is pending ends in a redirect chain
    # (login → /oauth/authorize → the client's redirect_uri) when the user already
    # granted consent. form-action applies to that whole chain, so the sign-in forms
    # must allow the pending client's registered origins, and only those. See
    # OauthClientRedirectOrigins.
    content_security_policy do |policy|
      policy.form_action(:self, *pending_oauth_client_origins)
    end
  end

  private

  def pending_oauth_client_origins
    return [] unless session[:oauth_return_to].present? && session[:oauth_client_id].present?

    redirect_origins_for(Doorkeeper::Application.find_by(uid: session[:oauth_client_id]))
  end

  # factor is the one that was just verified (see LoginAttempt::FACTORS).
  def begin_login(user, factor)
    attempt = LoginAttempt.start!(user, factor)
    return complete_login(attempt) if attempt.enough_factors?

    cookies.signed[ATTEMPT_COOKIE] = {
      value: attempt.browser_token, expires: attempt.expires_at,
      httponly: true, secure: Rails.env.production?, same_site: :lax
    }
    respond_to do |format|
      format.html { redirect_to login_attempt_path(attempt) }
      format.json { render json: { error: "second_factor_required", redirect_to: login_attempt_path(attempt) }, status: :unauthorized }
    end
  end

  def complete_login(attempt)
    user = attempt.user

    # Rotate the session id before establishing the login (session fixation),
    # preserving any in-progress OAuth context across the reset.
    reset_session_preserving_oauth
    session[:user_id] = user.id

    # Back the login with a user_sessions record so it can be validated (and
    # revoked) on subsequent requests.
    opened = attempt.open_session!(
      session_token: session.id.to_s,
      expiration_at: user.session_duration_seconds.seconds.from_now,
      ip: request.remote_ip,
      last_seen_at: Time.zone.now,
      **session_device_attributes
    )
    return refuse_login unless opened

    cookies.delete(ATTEMPT_COOKIE)
    LinkDirectoryAccountJob.perform_later(user.id) if DirectoryPasswords.enabled? && !DirectoryPasswords.linked?(user)

    destination = post_login_destination

    respond_to do |format|
      format.html { redirect_to destination, notice: "Signed in." }
      format.json { render json: { user: UserSerializer.render(user) }, status: :ok }
    end
  end

  # The attempt was over by the time its session was due: used in a second
  # request, expired, or the account was locked.
  def refuse_login
    session.delete(:user_id)
    message = "That sign-in is no longer valid. Sign in again."
    respond_to do |format|
      format.html { redirect_to login_path, alert: message }
      format.json { render json: { error: message }, status: :unauthorized }
    end
  end

  # Device metadata for a new session: browser/OS parsed from the user agent,
  # fingerprint and timezone from hidden fields the login forms fill in via JS
  # (blank when JS didn't run — the session is still created without them).
  def session_device_attributes
    browser = Browser.new(request.user_agent)

    {
      device_info: browser.known? ? "#{browser.name} #{browser.version}" : request.user_agent,
      os_info: browser.platform.unknown? ? nil : "#{browser.platform.name} #{browser.platform.version}",
      fingerprint: params[:fingerprint].to_s.first(255).presence,
      timezone: params[:timezone].to_s.first(64).presence
    }
  end

  # Resume an authorize request that sent the user here to sign in, rather than
  # dropping them on the dashboard. This matters most for magic links: signing in
  # means leaving for an email client and coming back on a fresh request, so
  # without this the client that started the flow waits for a callback that never
  # arrives.
  #
  # The value comes out of the session and goes straight into redirect_to, so
  # only a local /oauth/authorize path is honoured — anything else is discarded
  # rather than turned into an open redirect.
  #
  # Otherwise, return to the protected page that asked for the sign-in (see
  # ReturnAfterSignIn). Both keys are taken out, so neither one outlives this
  # sign-in.
  def post_login_destination
    oauth_return_to = session.delete(:oauth_return_to).to_s
    return_to = take_return_path
    # This sign-in answers prompt=login and max_age. They stay in the stored
    # path until now, so a browser that was already signed in is still asked.
    return OidcReauthentication.satisfied_path(oauth_return_to) if oauth_return_to.start_with?("/oauth/authorize")

    return_to || root_path
  end

end
