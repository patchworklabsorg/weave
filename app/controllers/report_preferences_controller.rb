# frozen_string_literal: true

# The page behind the link in a monthly report, and in the email that asks a
# guardian if they want one (see ReportPreference). No account is needed: the
# signed token is the proof. Opening the page changes nothing, because mail
# scanners open links.
class ReportPreferencesController < ApplicationController
  skip_before_action :authenticate_user!
  # The mail program posts here with no session (RFC 8058).
  skip_before_action :verify_authenticity_token, only: :unsubscribe

  layout "sessions"

  before_action :set_preference

  def show; end

  def update
    on = params[:reports] == "1"
    # The member can't turn on their guardian's report from their own session.
    @preference.set!(on) unless on && (own_guardian? || !@preference.can_turn_on?)
    redirect_to report_preference_path(token: params[:token])
  end

  def unsubscribe
    @preference.set!(false)
    head :ok
  end

  private

  def set_preference
    @preference = ReportPreference.find(params[:token])
    render :invalid, status: :not_found if @preference.nil?
  end

  def own_guardian? = @preference.member.present? && current_user&.id == @preference.member.id

end
