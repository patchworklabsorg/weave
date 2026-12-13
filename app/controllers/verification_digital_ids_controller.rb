# frozen_string_literal: true

# The member's side of the digital ID path (see DigitalIdProvider and
# VerificationFlow): open the provider's check again, stop it, and come back
# from it. VerificationsController#create starts the first check.
class VerificationDigitalIdsController < ApplicationController
  include DigitalIdCheck

  before_action :forbid_impersonation, only: %i[create destroy]
  before_action :set_verification

  # "Open the check again": the member left the provider's page.
  def create
    return redirect_to(verification_path) unless @verification&.digital_id_pending?

    open_digital_id_check(@verification)
  end

  # "Stop this check": the member wants to start again, or to upload.
  def destroy
    if @verification&.digital_id_pending? && VerificationFlow.close_digital_id(@verification, reason: :cancelled, actor: current_user)
      redirect_to verification_path, notice: t("verification.digital_id.cancelled")
    else
      redirect_to verification_path
    end
  end

  # The provider sends the member back here. The provider's webhook brings
  # the result too, so a provider that does not answer now is not an error.
  def return
    begin
      VerificationFlow.refresh_digital_id(@verification) if @verification&.digital_id_pending?
    rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured => e
      Rails.logger.warn("Digital ID result not read on return: #{e.message}")
    end
    redirect_to verification_path, notice: t("verification.digital_id.returned", provider: digital_id_provider_name)
  end

  private

  def set_verification
    @verification = current_user.latest_verification
  end

end
