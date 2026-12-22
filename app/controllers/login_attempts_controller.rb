# frozen_string_literal: true

# The second step of a sign-in, for a member with two-factor sign-in: a code
# from the authenticator app or a backup code. The page also offers a passkey,
# which goes to AuthController#passkey_login, because it signs in alone.
class LoginAttemptsController < ApplicationController
  include CompletesLogin

  CODE_ERRORS = {
    invalid: "That code isn't right, or it was already used. Try another code.",
    throttled: "Too many wrong codes. Wait 15 minutes, or sign in with a passkey."
  }.freeze

  skip_before_action :authenticate_user!
  before_action :load_attempt

  layout "sessions"

  def show
  end

  def update
    kind = TwoFactor.check(@attempt.user, params[:otp_code])
    if CODE_ERRORS.key?(kind)
      refuse_code(CODE_ERRORS[kind])
      return
    end

    @attempt.add_factor!(kind)
    complete_login(@attempt)
  end

  private

  # Without an app, the second step is a passkey or a backup code. A
  # compromised passkey leaves only the backup code.
  def load_second_factors(user)
    @app_on = user.two_factor_on?
    @passkey_on = user.passkeys.active.exists?
    @instruction =
      if @app_on then "Enter the 6-digit code from your authenticator app"
      elsif @passkey_on then "Use your passkey"
      else "Enter a backup code"
      end
  end

  def refuse_code(message)
    respond_to do |format|
      format.html do
        flash.now[:alert] = message
        render :show, status: :unprocessable_content
      end
      format.json { render json: { error: message }, status: :unprocessable_content }
    end
  end

  # Only the browser that verified the first factor has the cookie.
  def load_attempt
    @attempt = LoginAttempt.open.find_by_public_param(params[:id])
    if @attempt&.started_in_browser?(cookies.signed[CompletesLogin::ATTEMPT_COOKIE])
      load_second_factors(@attempt.user)
      return
    end

    redirect_to login_path, alert: "That sign-in has expired. Sign in again."
  end

end
