# frozen_string_literal: true

# The page a parent or guardian opens from the consent email (see
# GuardianConsent). No account is needed: the link token is the proof. The
# guardian reads what Patchwork Labs is and gives consent, and can later take
# it back from the same link.
class GuardianConsentsController < ApplicationController
  skip_before_action :authenticate_user!

  layout "sessions"

  before_action :set_consent

  def show
    render_state
  end

  def create
    return render_state unless @consent.pending? && !@consent.link_expired?

    @form_errors = {}
    # The member can't consent for themselves from their own session.
    @form_errors[:confirm] = t("guardian_consent.page.self_error", first_name: @user.first_name) if current_user&.id == @consent.user_id
    @form_errors[:confirm] ||= t("guardian_consent.page.confirm_error") unless params[:confirm] == "1"
    @form_errors[:signed_name] = t("guardian_consent.page.signed_name_error") if params[:signed_name].to_s.strip.blank?
    @form_errors.merge!(other_guardian_errors)
    return render_state(status: :unprocessable_content) if @form_errors.any?

    GuardianConsentFlow.grant(@consent, token: params[:token], signed_name: params[:signed_name].to_s.strip.truncate(100),
                                        ip: request.remote_ip, user_agent: request.user_agent,
                                        fingerprint: params[:fingerprint], reports: params[:monthly_reports] == "1",
                                        other: other_guardian)
    redirect_to guardian_consent_path(token: params[:token])
  end

  # The guardian who consented changes their choice about the monthly report.
  def reports
    if @consent.granted? && !own_session?
      GuardianContacts.from_consent(@consent, reports: params[:monthly_reports] == "1")
    end
    redirect_to guardian_consent_path(token: params[:token])
  end

  # The guardian who consented adds another parent or guardian.
  def add_guardian
    return render_state unless @consent.granted? && @user.minor? && !own_session?

    @form_errors = other_guardian ? {} : { other_guardian_name: t("guardian_contact.page.other_missing") }
    if other_guardian
      result = GuardianContacts.add(@user, **other_guardian)
      return redirect_to(guardian_consent_path(token: params[:token]), notice: t("guardian_contact.page.other_added", email: result.contact.email)) if result.success?

      @form_errors = other_errors(result.errors)
    end
    render_state(status: :unprocessable_content)
  end

  def destroy
    GuardianConsentFlow.revoke(@consent) if @consent.granted?
    redirect_to guardian_consent_path(token: params[:token])
  end

  private

  def set_consent
    @consent = GuardianConsent.for_token(params[:token])
    @user = @consent&.user
    render_state(status: :not_found) if @consent.nil? || @user.nil?
  end

  def own_session? = current_user&.id == @consent.user_id

  # The optional second guardian on the form, or nil when both fields are empty.
  def other_guardian
    name, email = params.values_at(:other_guardian_name, :other_guardian_email).map { |value| value.to_s.strip }
    { name:, email: } if name.present? || email.present?
  end

  # Checked before the consent is recorded, so a typing error does not lose
  # the second guardian.
  def other_guardian_errors
    return {} if other_guardian.nil?

    contact = @user.guardian_contacts.new(**other_guardian)
    errors = contact.valid? ? {} : contact.errors.to_hash(true).transform_values(&:first)
    errors[:email] ||= t("guardian_contact.page.other_is_you") if contact.email == @consent.guardian_email
    @user.association(:guardian_contacts).reset
    other_errors(errors)
  end

  def other_errors(errors)
    { other_guardian_name: errors[:name], other_guardian_email: errors[:email] || errors[:base] }.compact
  end

  # One page, with a part for each state of the consent.
  def render_state(status: :ok)
    @state = if @consent.nil? || @consent.superseded? then :invalid
             elsif @consent.pending? then @consent.link_expired? ? :expired : :form
             else
               @consent.status.to_sym
             end
    render :show, status:
  end

end
