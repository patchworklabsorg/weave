# frozen_string_literal: true

# The page that both links of a primary email change open (see
# EmailChangeRequest). The link token is the proof of the address, so no
# sign-in is needed: people often open mail in another browser.
#
# The GET never changes anything, because mail scanners follow links. Each
# step is a button on the page.
class EmailChangesController < ApplicationController
  skip_before_action :authenticate_user!

  layout "sessions"

  before_action :set_request

  def show
    @step = @request.step_for(params[:token])
  end

  def update
    case @request.step_for(params[:token])
    when :approve then @request.verify_old_email!
    when :confirm then @request.verify_new_email!
    end
    redirect_to email_change_path(token: params[:token])
  rescue ActiveRecord::RecordInvalid => e
    # Old account data can fail a newer validation (a phone number, say).
    Rails.logger.warn "Email change #{@request.public_id} failed: #{e.record.errors.attribute_names.join(', ')}"
    redirect_to email_change_path(token: params[:token]), alert: "We couldn't change the email because some account details are not valid. Check your profile, or contact an administrator."
  end

  def destroy
    @request.cancel!
    redirect_to email_change_path(token: params[:token])
  end

  private

  def set_request
    @request = EmailChangeRequest.for_token(params[:token])
    return if @request

    redirect_to current_user ? edit_profile_path : login_path, alert: "We don't recognize that email change link. It may have been copied incompletely."
  end

end
