# frozen_string_literal: true

# /step_up: a signed-in member proves again who they are, with a passkey or an
# emailed code, before a sensitive action (docs/STEP_UP.md).
#
# The action and the page to go back to travel in the URL. Neither is trusted:
# the action must be in StepUp::ACTIONS, the page must be a local path, and
# each request checks which methods the action allows.
class StepUpController < ApplicationController
  include OauthClientRedirectOrigins
  include PasskeyChallenges

  PASSKEY_ERRORS = {
    expired: "The passkey request timed out. Try again.",
    invalid: "We couldn't verify that passkey. Try again.",
    unknown: "That passkey isn't set up for your account. Try another one.",
    compromised: "That passkey is turned off because it may have been copied. Use another way to confirm.",
    inactive: "This account can't sign in right now. Contact an administrator for help."
  }.freeze

  # A confirmation for an OAuth client can end in a redirect to that client
  # (see OauthClientRedirectOrigins and AuthController).
  content_security_policy do |policy|
    policy.form_action(:self, *redirect_origins_for(returning_oauth_application))
  end

  before_action :load_action
  before_action :refuse_while_impersonating
  before_action :require_email_method, only: [:email_code, :verify_code]

  layout "sessions"

  def show
    @methods = step_up_methods
    @code_sent = params[:code_sent].present? && @methods.include?(:email)
  end

  def email_code
    code = current_user_session.issue_step_up_code!(action: @step_up_action.key)
    if code
      StepUpMailer.code(current_user, LinkToken.new(code), @step_up_action.key.to_sym).deliver_later
      redirect_to step_up_page(code_sent: 1), notice: "We sent a code to #{current_user.email}."
    else
      redirect_to step_up_page(code_sent: 1), alert: "Wait a minute before you ask for another code."
    end
  end

  def verify_code
    if current_user_session.consume_step_up_code!(action: @step_up_action.key, code: params[:otp])
      complete_step_up
    else
      redirect_to step_up_page(code_sent: 1), alert: "That code is wrong or has expired. Try again, or ask for a new one."
    end
  end

  def passkey_options
    options = PasskeyAuthentication.step_up_options(current_user)
    store_passkey_challenge(:step_up, options.challenge)
    render json: options
  end

  def passkey
    PasskeyAuthentication.authenticate!(
      credential: params[:credential].to_s,
      challenge: take_passkey_challenge(:step_up),
      user: current_user
    )
    complete_step_up
  rescue PasskeyAuthentication::Failure => e
    redirect_to step_up_page, alert: PASSKEY_ERRORS.fetch(e.reason)
  end

  private

  def complete_step_up
    current_user_session.record_step_up!(action: @step_up_action.key)
    redirect_to @return_to, notice: @step_up_action.done
  end

  def load_action
    @step_up_action = StepUp.find(params[:action_type])
    return redirect_to(profile_path, alert: "We couldn't find what you wanted to confirm. Try again.") if @step_up_action.nil?

    @return_to = safe_local_path(params[:return_to]) || @step_up_action.return_to
  end

  def refuse_while_impersonating
    redirect_to root_path, alert: "You can't confirm a user's identity while impersonating them." if impersonating?
  end

  def require_email_method
    redirect_to step_up_page, alert: "Use a passkey to confirm this." unless step_up_methods.include?(:email)
  end

  def step_up_methods = StepUp.methods_for(current_user, @step_up_action)

  def step_up_page(**extra)
    step_up_path(action_type: @step_up_action.key, return_to: @return_to, **extra)
  end

  def returning_oauth_application
    return_to = safe_local_path(params[:return_to])
    return unless return_to&.start_with?("/oauth/authorize?")

    client_id = Rack::Utils.parse_query(URI.parse(return_to).query)["client_id"]
    Doorkeeper::Application.find_by(uid: client_id) if client_id.is_a?(String)
  end

end
