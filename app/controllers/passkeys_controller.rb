# frozen_string_literal: true

# A member's passkeys, on /profile/passkeys: list them, add one, remove one.
#
# Adding a passkey gives a new way into the account, and removing one takes a
# way away. Both need a step-up (docs/STEP_UP.md), both are refused while an
# admin impersonates the member, and the member gets an email each time.
class PasskeysController < ApplicationController
  include PasskeyChallenges
  include ShowsBackupCodes

  REGISTRATION_ERRORS = {
    expired: "The passkey request timed out. Try again.",
    invalid: "We couldn't add that passkey. Try again.",
    duplicate: "That passkey is already set up for Weave."
  }.freeze

  before_action :refuse_while_impersonating, only: [:options, :create, :destroy]
  before_action -> { require_step_up(:add_passkey, return_to: passkeys_path) }, only: [:options, :create]
  before_action -> { require_step_up(:remove_passkey, return_to: passkeys_path) }, only: [:destroy]

  def index
    @passkeys = current_user.passkeys.order(created_at: :desc)
  end

  # Step one of adding a passkey: the options for navigator.credentials.create.
  def options
    options = PasskeyAuthentication.registration_options(current_user)
    store_passkey_challenge(:registration, options.challenge)
    render json: options
  end

  # Step two: the new credential, signed with the challenge from step one.
  def create
    challenge = take_passkey_challenge(:registration)
    setup_due = current_user_session.two_factor_setup_due?
    # One transaction: for an account that needs two-factor sign-in, the
    # passkey ends every session that has one factor.
    passkey, codes = User::Passkey.transaction do
      added = PasskeyAuthentication.register!(
        current_user, credential: params[:credential].to_s, challenge:, nickname: params[:nickname]
      )
      [added, TwoFactor.passkey_added!(current_user, current_session: current_user_session)]
    end
    rotate_session
    UserMailer.passkey_added(passkey).deliver_later
    return show_backup_codes(codes) if codes

    next_path = take_destination if setup_due
    redirect_to next_path || passkeys_path, notice: "Passkey added. You can use it the next time you sign in."
  rescue PasskeyAuthentication::Failure => e
    redirect_to passkeys_path, alert: REGISTRATION_ERRORS.fetch(e.reason, REGISTRATION_ERRORS[:invalid])
  end

  def destroy
    passkey = find_passkey
    if passkey.nil?
      redirect_to passkeys_path, alert: "Passkey not found."
      return
    end

    unless TwoFactor.may_remove_passkey?(passkey)
      redirect_to passkeys_path, alert: "Your account needs two-factor sign-in. Add another passkey or an authenticator app before you remove this one."
      return
    end

    passkey.destroy!
    consume_step_up!
    UserMailer.passkey_removed(current_user, passkey.display_name).deliver_later
    redirect_to passkeys_path, notice: "Passkey removed."
  end

  private

  def two_factor_setup_page? = true

  def refuse_while_impersonating
    return unless impersonating?

    message = "You can't change passkeys while impersonating a user."
    respond_to do |format|
      format.html { redirect_to passkeys_path, alert: message }
      format.json { render json: { error: message }, status: :forbidden }
    end
  end

  def find_passkey
    current_user.passkeys.find_by_public_param(params[:id])
  end

end
