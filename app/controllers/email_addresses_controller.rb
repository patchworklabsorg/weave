# frozen_string_literal: true

class EmailAddressesController < ApplicationController
  include PasskeyChallenges

  STEP_UP_ERRORS = {
    expired: "The passkey request timed out. Try again.",
    unknown: "Use a passkey that belongs to this account.",
    compromised: "That passkey is turned off because it may have been copied. Remove it and add a new one."
  }.freeze

  skip_before_action :authenticate_user!, only: [:confirm]
  before_action :refuse_primary_change_while_impersonating, only: [:make_primary_options, :make_primary]

  def create
    @email_address = current_user.email_addresses.new(email_address_params)

    if @email_address.save
      @email_address.send_confirmation_email
      redirect_to edit_profile_path, notice: "#{@email_address.email} added. Check that inbox for a confirmation link."
    else
      redirect_to edit_profile_path, alert: @email_address.errors.full_messages.to_sentence
    end
  end

  # Confirmation links work whether or not the user is signed in — possession
  # of the token is the proof of ownership.
  def confirm
    email_address = params[:token].present? ? EmailAddress.find_by(confirmation_token: params[:token]) : nil
    destination = current_user ? edit_profile_path : login_path

    if email_address.nil?
      redirect_to destination, alert: "Invalid confirmation token."
    elsif email_address.confirmed?
      redirect_to destination, notice: "This email address has already been confirmed."
    else
      email_address.confirm!
      redirect_to destination, notice: "#{email_address.email} has been confirmed."
    end
  end

  # The passkey challenge for #make_primary.
  def make_primary_options
    options = PasskeyAuthentication.step_up_options(current_user)
    store_passkey_challenge(:email_change, options.challenge)
    render json: options
  end

  # Starts a primary email change. It needs a passkey: an email link must not
  # be enough to move the address that email links go to. The change is done
  # after both addresses agree (see EmailChangeRequest).
  def make_primary
    email_address = find_email_address
    if email_address.nil?
      redirect_to edit_profile_path, alert: "Email address not found."
      return
    end

    if email_address.primary? || !email_address.confirmed?
      redirect_to edit_profile_path, alert: "Only a confirmed address that isn't primary yet can become your primary email."
      return
    end
    if current_user.passkeys.active.none?
      redirect_to passkeys_path, alert: "Add a passkey first. You need one to change your primary email."
      return
    end

    PasskeyAuthentication.step_up!(current_user, credential: params[:credential].to_s, challenge: take_passkey_challenge(:email_change))
    change = EmailChangeRequest.start!(current_user, new_email: email_address.email, requested_from_ip: request.remote_ip)
    redirect_to edit_profile_path, notice: "Check #{change.old_email} for a link to approve the change."
  rescue PasskeyAuthentication::Failure => e
    redirect_to edit_profile_path, alert: STEP_UP_ERRORS.fetch(e.reason, "We couldn't verify that passkey. Try again.")
  end

  def resend_confirmation
    email_address = find_email_address
    if email_address.nil?
      redirect_to edit_profile_path, alert: "Email address not found."
      return
    end

    if email_address.confirmed?
      redirect_to edit_profile_path, notice: "#{email_address.email} is already confirmed."
    elsif email_address.confirmation_period_valid?
      time_left = 5.minutes - (Time.current - email_address.confirmation_sent_at)
      minutes_left = (time_left / 60).ceil
      redirect_to edit_profile_path, alert: "Please wait #{minutes_left} #{'minute'.pluralize(minutes_left)} before requesting another confirmation email."
    else
      email_address.send_confirmation_email
      redirect_to edit_profile_path, notice: "Confirmation email sent to #{email_address.email}."
    end
  end

  def destroy
    email_address = find_email_address
    if email_address.nil?
      redirect_to edit_profile_path, alert: "Email address not found."
      return
    end

    if email_address.destroy
      redirect_to edit_profile_path, notice: "#{email_address.email} removed."
    else
      redirect_to edit_profile_path, alert: email_address.errors.full_messages.to_sentence
    end
  end

  private

  def refuse_primary_change_while_impersonating
    return unless impersonating?

    message = "You can't change the primary email while impersonating a user."
    respond_to do |format|
      format.html { redirect_to edit_profile_path, alert: message }
      format.json { render json: { error: message }, status: :forbidden }
    end
  end

  # Email addresses are addressed by their encoded public id in URLs. Resolve
  # that back to the primary key so we can scope to the current user.
  def find_email_address
    current_user.email_addresses.find_by_public_param(params[:id])
  end

  def email_address_params
    params.require(:email_address).permit(:email)
  end

end
