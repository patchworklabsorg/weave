# frozen_string_literal: true

# The member's authenticator app: set it up (create, show the QR code, update
# with the first code) and turn it off.
class TotpsController < ApplicationController
  include ManagesTwoFactor

  # Before require_code, so a refusal does not use a backup code up.
  before_action :refuse_last_factor, only: [:destroy]
  before_action :require_code, only: [:destroy]
  # An app can give a step-up later, so a session alone must not add one.
  before_action -> { require_step_up(:add_totp, return_to: action_name == "create" ? two_factor_path : totp_path) }, only: [:create, :show, :update]

  def show
    @totp = current_user.totp
    unless @totp&.setup_open?
      redirect_to two_factor_path
      return
    end

    response.headers["Cache-Control"] = "no-store"
  end

  def create
    if TwoFactor.start_setup!(current_user)
      redirect_to totp_path
    else
      redirect_to two_factor_path, alert: "An authenticator app is already on. Turn it off first."
    end
  end

  def update
    result = TwoFactor.finish_setup!(current_user, params[:otp_code], current_session: current_user_session)
    if result.is_a?(Array)
      rotate_session
      return show_backup_codes(result)
    end

    redirect_to (%i[expired already_on].include?(result) ? two_factor_path : totp_path), alert: ManagesTwoFactor::CODE_ERRORS.fetch(result)
  end

  def destroy
    TwoFactor.turn_off!(current_user)
    redirect_to two_factor_path, notice: "The authenticator app is off."
  end

  private

  def refuse_last_factor
    return if TwoFactor.may_turn_off?(current_user)

    redirect_to two_factor_path, alert: "Your account needs two-factor sign-in. Add a passkey before you turn off your app."
  end

end
