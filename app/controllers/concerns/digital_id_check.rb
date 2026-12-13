# frozen_string_literal: true

# For the member's verification pages: send the member to the check of the
# digital ID provider (see DigitalIdProvider and VerificationFlow).
module DigitalIdCheck
  extend ActiveSupport::Concern

  included do
    # The forms on the verification page redirect to the provider's page, and
    # the page's form-action rule covers the redirect too.
    content_security_policy do |policy|
      origins = DigitalIdProvider.current&.form_action_origins
      policy.form_action :self, *origins if origins.present?
    end
  end

  private

  # Starts the provider's check and redirects the member to it. When the
  # provider can't be reached, the attempt closes and the member can start
  # again, with the provider or with an upload.
  def open_digital_id_check(verification)
    url = VerificationFlow.start_digital_id(verification, return_url: return_verification_digital_id_url)
    return redirect_to(url, allow_other_host: true) if url

    VerificationFlow.close_digital_id(verification, reason: :unavailable, actor: current_user)
    redirect_to verification_path, alert: t("verification.digital_id.unavailable", provider: digital_id_provider_name)
  end

  def digital_id_provider_name = DigitalIdProvider.current&.name || t("verification.digital_id.provider_fallback")

  # An admin who impersonates a member must not start an ID check for them.
  def forbid_impersonation
    return unless impersonating?

    redirect_to verification_path, alert: "You can't upload an ID while you impersonate a member."
  end
end
