# frozen_string_literal: true

# The identity team's side of verification (see VerificationFlow): the queue,
# pre-review, the call outcome and escalations.
class Identity::VerificationsController < Identity::BaseController
  include SecureImageResponse

  keyboard_hint :list, only: :index

  RECENT_LIMIT = 20

  before_action :set_verification, except: :index

  def index
    @awaiting_pre_review = Verification.submitted.document_calls.includes(:user).order(:created_at)
    @digital_id_checks = Verification.submitted.digital_id_calls.includes(:user).order(:created_at)
    @in_pre_review = Verification.pre_review.includes(:user, :pre_reviewer).order(:pre_review_started_at)
    @awaiting_details = Verification.waiting_for_details.includes(:user).order(:pre_reviewed_at)
    @awaiting_guardian = Verification.waiting_for_guardian.includes(:user).order(:pre_reviewed_at)
    @awaiting_call = Verification.waiting_for_call_time.includes(:user).order(:pre_reviewed_at)
    @calls = Verification.call_scheduled.includes(:user).order(:call_scheduled_for)
    @escalations = Verification.escalation_open.includes(:user).order(:escalated_at)
    # A replaced attempt is in the chain on the page of the newer one.
    @recent = Verification.not_replaced.where(status: %w[verified failed needs_resubmission]).includes(:user)
                          .order(updated_at: :desc).limit(RECENT_LIMIT)
  end

  def show
    load_page
    load_digital_id_reading if @verification.awaiting_call? && @verification.digital_id_hold == "details"
    record_details_access if shows_member_details?
  end

  # The call page: the verifier opens it when the call starts. It shows the
  # account values to check and the outcome form, step by step.
  def call
    load_page
    set_keyboard_shortcut(:back, identity_verification_path(@verification))
    if can_run_call?
      record_details_access
      return load_digital_id_reading
    end

    redirect_to identity_verification_path(@verification), alert: call_blocked_message
  end

  def start_pre_review
    if VerificationFlow.start_pre_review(@verification, by: current_user)
      redirect_to identity_verification_path(@verification), notice: "You took this attempt for pre-review."
    else
      redirect_to identity_verification_path(@verification), alert: "This attempt can't go to pre-review now, or it is your own."
    end
  end

  # The pre-reviewer opens the ID image in the secure viewer. Every view is
  # logged. The bytes go only to the viewer script (see SecureImageResponse).
  def image
    data = VerificationFlow.pre_review_document(@verification, by: current_user)
    if data.nil?
      render_secure_image_error("Only the pre-reviewer can open the image, and only during pre-review. " \
                                "Use break-glass for any other access.")
      return
    end

    render_secure_image(data:, content_type: @verification.id_document.content_type, subject_id: @verification.public_id)
  ensure
    data&.replace("")
  end

  # The pre-reviewer opens the residency proof document that came with the
  # ID, in the same secure viewer.
  def residency_image
    check = ResidencyFlow.check_for(@verification)
    data = check && ResidencyFlow.pre_review_document(check, by: current_user)
    if data.nil?
      render_secure_image_error("Only the pre-reviewer can open the residency document, and only during pre-review.")
      return
    end

    render_secure_image(data:, content_type: check.document.content_type, subject_id: @verification.public_id)
  ensure
    data&.replace("")
  end

  def reject_document
    if VerificationFlow.reject_document(@verification, by: current_user, note: params[:note].to_s.strip)
      redirect_to identity_verification_path(@verification), notice: "The member was asked for a new document."
    else
      redirect_to identity_verification_path(@verification), alert: KeyCustody.warning_for_pre_review ||
                                                                    "Write what the member must fix. The attempt must be in pre-review."
    end
  end

  def take_over_pre_review
    if VerificationFlow.take_over_pre_review(@verification, by: current_user)
      redirect_to identity_verification_path(@verification), notice: "You are now the pre-reviewer. The hand-over is logged."
    else
      redirect_to identity_verification_path(@verification),
                  alert: "Only another identity team member can take over, while the attempt is in pre-review."
    end
  end

  def approve_document
    if VerificationFlow.approve_document(@verification, by: current_user)
      redirect_to identity_verification_path(@verification),
                  notice: "Document OK. Agree a call time with the member by email or Slack, then record it here."
    else
      redirect_to identity_verification_path(@verification), alert: KeyCustody.warning_for_pre_review ||
                                                                    "Only the pre-reviewer can mark the document OK, during pre-review."
    end
  end

  def schedule_call
    zone = form_time_zone
    unless zone
      return redirect_to identity_verification_path(@verification),
                         alert: "Weave does not know the time zone #{params[:time_zone].to_s.first(64)}, so it did not record the call time. Tell the Weave team."
    end

    at = form_time(params[:call_scheduled_for])
    if VerificationFlow.schedule_call(@verification, by: current_user, at:)
      local = at.in_time_zone(zone)
      redirect_to identity_verification_path(@verification),
                  notice: "The call is on #{local.strftime("%b %-d, %Y at %-I:%M %p %Z")} (#{at.utc.strftime("%H:%M UTC")}). We emailed the member."
    else
      redirect_to identity_verification_path(@verification),
                  alert: "Give a time in the future. The document must be OK first, or the attempt must have a call."
    end
  end

  # The verifier wants a call before this attempt can pass.
  def request_call
    if VerificationFlow.request_call(@verification, by: current_user)
      redirect_to identity_verification_path(@verification), notice: "This attempt now needs a call. Agree a time with the member, then record it here."
    else
      redirect_to identity_verification_path(@verification), alert: "This attempt does not wait for anything now, or it is your own."
    end
  end

  # The verifier drops the call of an attempt from before the holds.
  def skip_call
    result = VerificationFlow.skip_call(@verification, by: current_user)
    if !result.success?
      redirect_to identity_verification_path(@verification), alert: result.errors.values.first
    elsif result.verification.verified?
      redirect_to identity_verification_path(@verification), notice: "The member is verified. No call is needed."
    else
      redirect_to identity_verification_path(@verification), notice: "Weave could not pass this attempt with no call. Read what it waits for now."
    end
  rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured
    redirect_to identity_verification_path(@verification), alert: "Weave could not read the ID check from the provider. Try again in a minute."
  end

  # The verifier types what the provider could not read. Never stored.
  def give_details
    result = VerificationFlow.give_digital_id_details(@verification, by: current_user, country_of_birth: params[:country_of_birth].to_s,
                                                                     issuing_region: params[:issuing_region].to_s)
    if !result.success?
      redirect_to identity_verification_path(@verification), alert: result.errors.values.first
    elsif result.verification.verified?
      redirect_to identity_verification_path(@verification), notice: "The member is verified. No call is needed."
    else
      redirect_to identity_verification_path(@verification), notice: "Weave could not pass this attempt with no call. Read what it waits for now."
    end
  rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured
    redirect_to identity_verification_path(@verification), alert: "Weave could not read the ID check from the provider. Try again in a minute."
  end

  def decide
    result = record_outcome
    if result.success?
      redirect_to identity_verification_path(@verification), notice: "Recorded the outcome: #{result.verification.status}."
    elsif (@mismatch = result.errors.slice(*VerificationFlow::MISMATCH_KEYS)).any?
      # Show the form again with what the verifier typed (never stored), so
      # they can correct the entry or fail the call.
      @decision_values = decision_form_values
      flash.now[:alert] = mismatch_alert(@mismatch)
      load_page
      load_digital_id_reading
      record_details_access if @user
      render :call, status: :unprocessable_content
    else
      back = @verification.reload.call_scheduled? ? call_identity_verification_path(@verification) : identity_verification_path(@verification)
      redirect_to back,
                  alert: "Outcome not recorded: #{result.errors.map { |key, message| key == :base ? message : "#{key.to_s.humanize} #{message}" }.join('. ')}."
    end
  rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured
    redirect_to call_identity_verification_path(@verification),
                alert: "Outcome not recorded: Weave could not read the result of the ID check from the provider. Try again in a minute."
  end

  def resolve_escalation
    if VerificationFlow.resolve_escalation(@verification, by: current_user, resolution: params[:resolution].to_s,
                                                          note: params[:note].to_s.strip)
      redirect_to identity_verification_path(@verification), notice: "The escalation is resolved."
    else
      redirect_to identity_verification_path(@verification), alert: "Only an identity team lead can resolve an escalation, with a note."
    end
  end

  private

  def load_page
    @user = @verification.user
    @events = @verification.events.includes(:actor)
    @chain = @verification.chain
    @excluded_ids = VerificationFlow.excluded_verifier_ids(@user)
    @team = User.identity_team.where.not(id: [current_user.id, @verification.user_id].compact).order(:first_name)
    @break_glass_records = @verification.break_glass_records.includes(:requested_by, :approvers).order(created_at: :desc)
    @residency_check = ResidencyFlow.check_for(@verification)
    @guardian_consent = call_guardian_consent
  end

  # Whether the attempt page shows the member's legal name and birthday (to the
  # pre-reviewer), the guardian contact or what the provider read from the ID.
  # The call page always does.
  def shows_member_details?
    return false if @user.nil? || @user == current_user

    (@verification.pre_review? && @verification.pre_reviewer == current_user) || @guardian_consent.present? || @digital_id_reading.present?
  end

  def record_details_access
    SensitiveDataAccess.record_routine!(admin: current_user, users: @user, reason: :identity_verification)
  end

  # Only a scheduled call of an account that exists, run by someone who is
  # not the member, did not fail the member before and passes the bootstrap
  # rule. VerificationFlow.decide checks these again.
  def can_run_call? = call_blocked_message.nil?

  def call_blocked_message
    if !@verification.call_scheduled? then "This attempt has no call to run now."
    elsif @user.nil? then "The member's account was deleted. There is no call to run."
    elsif @user == current_user then "This is your own verification. Another identity team member must run the call."
    elsif @excluded_ids.include?(current_user.id) then "You failed this member before. A different verifier must run this call."
    else IdentityGovernance.bootstrap_decision_error(current_user, @user)
    end
  end

  # The guardian to contact for a minor's call: the granted consent (the one
  # the call outcome records), or else the pending request, or else the
  # latest one (revoked or superseded), so the page can say why a pass is
  # blocked. Only while the call is being arranged.
  def call_guardian_consent
    return unless @user&.minor? && (@verification.awaiting_call? || @verification.call_scheduled?)

    @user.guardian_consents.granted.order(:granted_at).last || @user.current_guardian_consent ||
      @user.guardian_consents.order(:created_at).last
  end

  def set_verification
    @verification = Verification.find_by_public_param!(params[:id])
  end

  def yes_no(value)
    case value.to_s
    when "yes" then true
    when "no" then false
    end
  end


  # On a digital ID call the verifier gives only the outcome and what the
  # provider could not read. On a document call the verifier types everything.
  def record_outcome
    common = {
      by: current_user,
      outcome: params[:details_mismatch] == "1" ? "failed" : params[:outcome].to_s,
      reason: params[:reason].to_s.strip,
      second_verifier: (User.identity_team.find_by(p_id: params[:second_verifier]) if params[:second_verifier].present?),
      guardian_attended: params[:guardian_attended] == "1",
      details_mismatch: params[:details_mismatch] == "1",
      different_person_reason: params[:different_person_reason].to_s.strip.presence
    }
    if @verification.digital_id_session_id.present?
      typed = params[:identifiers].respond_to?(:permit) ? params[:identifiers].permit(:country_of_birth, :issuing_region) : {}
      return VerificationFlow.decide_digital_id(@verification, **common, country_of_birth: typed[:country_of_birth],
                                                                         issuing_region: typed[:issuing_region])
    end

    residency = { us_resident: yes_no(params[:us_resident]), us_state: params[:us_state].to_s, evidence_type: params[:residency_evidence].to_s }
    VerificationFlow.decide(@verification, **common, age_consistent: yes_no(params[:age_consistent]),
                                                     region_consistent: yes_no(params[:region_consistent]),
                                                     identifiers: identifiers_from_params, residency:)
  end

  # What the verifier typed in the outcome form, to show it again after a
  # name or birthday mismatch. It is never stored.
  def decision_form_values
    {
      second_verifier: params[:second_verifier].to_s, guardian_attended: params[:guardian_attended] == "1",
      age_consistent: params[:age_consistent].to_s, region_consistent: params[:region_consistent].to_s,
      us_resident: params[:us_resident].to_s, us_state: params[:us_state].to_s, residency_evidence: params[:residency_evidence].to_s,
      reason: params[:reason].to_s, different_person_reason: params[:different_person_reason].to_s,
      identifiers: params[:identifiers].respond_to?(:permit) ? params[:identifiers].permit(*VerificationIdentifiers.members).to_h.symbolize_keys : {}
    }
  end

  # What the provider read from the ID, for the call page of a digital ID
  # call: the page asks only for what the provider could not read. Never stored.
  def load_digital_id_reading
    return if @verification.digital_id_session_id.blank?

    @digital_id_reading = VerificationFlow.digital_id_reading(@verification)
  rescue DigitalIdProvider::Error, DigitalIdProvider::NotConfigured
    @digital_id_reading = nil # the page says that a pass must wait
  end

  # Says which field differs, never the account value.
  def mismatch_alert(mismatch)
    fields = []
    fields << "legal name" if mismatch.key?(:identifiers_legal_name)
    fields << "birthday" if mismatch.key?(:identifiers_date_of_birth)
    if @verification.digital_id_session_id.present?
      return "Outcome not recorded: the #{fields.join(' and ')} on the ID #{fields.size > 1 ? 'do' : 'does'} not match the member's account now. " \
             "Fail the call with \"Details don't match the account\", or ask the member to fix their account first."
    end
    "Outcome not recorded: the #{fields.join(' and ')} you typed #{fields.size > 1 ? 'do' : 'does'} not match the member's account. " \
      "Check the ID and correct the entry, or fail the call with \"Details don't match the account\"."
  end

  # The identifiers are never stored (see VerificationIdentifiers). They go
  # from the form to the decision and are then dropped.
  def identifiers_from_params
    raw = params[:identifiers]
    return nil if raw.blank?

    values = raw.permit(*VerificationIdentifiers.members).to_h.symbolize_keys
    return nil if values.values.all?(&:blank?)

    VerificationIdentifiers.from_params(values)
  end

end
