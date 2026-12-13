# frozen_string_literal: true

# The member's side of identity verification (see VerificationFlow): see the
# status, upload an ID, and upload again after a document problem or after
# the cooldown of a failed call.
class VerificationsController < ApplicationController
  include DigitalIdCheck

  before_action :forbid_impersonation, only: :create

  def show
    load_page
  end

  def create
    digital = params[:verification_method].to_s == "digital_id_call"
    return refuse_upload if !digital && DigitalIdProvider.available_to?(current_user)

    unless params[:data_notice_read] == "1"
      @form_errors = { (digital ? :digital_id : :data_notice_read) => t("verification.errors.data_notice") }
      return render_page_with_errors
    end
    return create_digital_id if digital

    if params[:id_document].blank?
      @form_errors = { id_document: t("verification.errors.document_missing") }
      return render_page_with_errors
    end

    result = VerificationFlow.submit(
      current_user,
      document: params[:id_document],
      document_type: params[:document_type].to_s,
      verification_method: "document_call",
      residency_document: params[:residency_document].presence,
      residency_evidence_type: params[:residency_evidence_type].to_s
    )
    if result.success?
      redirect_to verification_path, notice: t("verification.submitted")
    else
      @form_errors = result.errors
      render_page_with_errors
    end
  end

  private

  # The digital ID path: make the attempt, then send the member to the
  # provider's check.
  def create_digital_id
    result = VerificationFlow.submit(current_user, document: nil, document_type: nil, verification_method: "digital_id_call")
    return open_digital_id_check(result.verification) if result.success?

    @form_errors = { digital_id: result.errors.values.first }
    render_page_with_errors
  end

  # While the digital ID check is open to the member, it is the only way to
  # verify. The upload form comes back only when the check is closed (the
  # off switch or the monthly credit limit).
  # The page shows a :digital_id error in the check's card, which a member
  # with a blocker does not see: they get it as :base.
  def refuse_upload
    key = VerificationFlow.submission_blocker(current_user) ? :base : :digital_id
    @form_errors = { key => t("verification.errors.use_digital_id", provider: DigitalIdProvider.current.name) }
    render_page_with_errors
  end

  def load_page
    @latest = current_user.latest_verification
    @status = current_user.verification_status
    @blocker = VerificationFlow.submission_blocker(current_user)
    @attempts = current_user.verifications.order(created_at: :desc).to_a
    @residency_status = current_user.us_residency_status
    @residency_check = ResidencyFlow.current_check(current_user)
    @residency_latest = current_user.residency_checks.order(:created_at, :id).last
    @residency_blocker = ResidencyFlow.submission_blocker(current_user)
    @digital_id_provider = DigitalIdProvider.current if DigitalIdProvider.available_to?(current_user)
    @upload_form = @blocker.nil? && @digital_id_provider.nil?
  end

  def render_page_with_errors
    load_page
    render :show, status: :unprocessable_content
  end

end
