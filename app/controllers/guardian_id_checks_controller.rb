# frozen_string_literal: true

# The guardian's side of the ID check (see GuardianIdCheck): open the
# provider's check from the consent page, and come back from it. No account
# is needed: the link token is the proof, as on GuardianConsentsController.
class GuardianIdChecksController < ApplicationController
  skip_before_action :authenticate_user!

  layout "sessions"

  # The form on the consent page redirects to the provider's page, and the
  # page's form-action rule covers the redirect too.
  content_security_policy only: :create do |policy|
    origins = DigitalIdProvider.current&.form_action_origins
    policy.form_action :self, *origins if origins.present?
  end

  def create
    consent = GuardianConsent.for_token(params[:token])
    return redirect_to(guardian_consent_path(token: params[:token])) unless consent && GuardianIdCheck.offered?(consent)
    # The member can't pass the check for their guardian from their own session.
    return redirect_to(guardian_consent_path(token: params[:token])) if current_user&.id == consent.user_id

    # The return URL goes to the provider, so it carries no token. The token
    # stays in this browser's session, for the way back.
    session[:guardian_id_check_token] = params[:token]
    open_check(consent)
  end

  # The guardian wants a video call in place of the check.
  def call
    consent = GuardianConsent.for_token(params[:token])
    GuardianIdCheck.choose_call(consent) if consent && current_user&.id != consent.user_id
    redirect_to guardian_consent_path(token: params[:token])
  end

  # The provider sends the guardian back here. The provider's webhook brings
  # the result too, so a provider that does not answer now is not an error.
  # A guardian who did the check on another device has no token here, and
  # sees a page that sends them to the link in their email.
  def return
    token = session.delete(:guardian_id_check_token)
    consent = GuardianConsent.for_token(token)
    return render(:return) if consent.nil?

    begin
      GuardianIdCheck.refresh(consent)
    rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured => e
      Rails.logger.warn("Guardian ID result not read on return: #{e.message}")
    end
    redirect_to guardian_consent_path(token:)
  end

  private

  # The URL is the provider's answer to Weave, not a value from the request.
  def open_check(consent)
    url = GuardianIdCheck.start(consent, return_url: guardian_id_check_return_url)
    return redirect_to(url, allow_other_host: true) if url

    redirect_to guardian_consent_path(token: params[:token]), alert: t("guardian_consent.id_check.unavailable")
  end

end
