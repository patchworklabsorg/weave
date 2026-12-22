# frozen_string_literal: true

module Saml
  # SAML sign-in that starts at the service provider (see docs/SAML.md).
  #
  # The entry (`new` for HTTP-Redirect, `create` for HTTP-POST) checks and
  # stores the request, then sends the browser to `show`. It must never write
  # the session: a cross-site POST carries no session cookie (SameSite=Lax),
  # so a new one would replace the member's real session.
  #
  # `show` is a same-site GET, so it has the session. It makes the same access
  # decision as an OAuth sign-in (AppAccess) and posts the signed answer to
  # the ACS URL that Weave stores.
  class SsoController < ApplicationController
    layout "sessions"

    skip_before_action :authenticate_user!
    skip_before_action :track_user_session, :track_ahoy_visit, only: [:new, :create]
    skip_around_action :attribute_privileged_changes, only: [:new, :create]
    skip_forgery_protection only: :create
    prepend_before_action(only: [:new, :create]) { request.session_options[:skip] = true }

    # Chrome and Safari apply form-action to each redirect after the post, and
    # many service providers redirect to another origin. The page has no user
    # input, and its form goes only to the stored ACS URL.
    content_security_policy(only: :show) do |policy|
      policy.form_action(*[:self, :https, (:http if Rails.env.development?)].compact)
    end

    def new = receive_request(deflated: true)

    def create = receive_request(deflated: false)

    def show
      @saml_request = SamlRequest.live.find_by(handle: params[:handle].to_s)
      return show_error(:unknown_request, :not_found) unless @saml_request&.saml_service_provider&.enabled?

      return show_error(:impersonating, :forbidden) if impersonating?
      return answer_passive_visitor if @saml_request.is_passive && unfinished_sign_in

      forget_older_sign_in if unfinished_sign_in
      authenticate_user!
      return if performed?
      return show_error(:unknown_request, :not_found) unless saml_enabled?
      return deny("RequestUnsupported", result: "unsupported", reason: "force_authn") if @saml_request.force_authn
      return ask_for_birthday if birthday_needed?

      decide
    end

    private

    def receive_request(deflated:)
      checked = RequestValidator.call(params[:SAMLRequest], relay_state: params[:RelayState], deflated:)
      saml_request = SamlRequest.create!(**checked.to_h)
      redirect_to saml_sso_resume_path(handle: saml_request.handle), status: :see_other
    rescue RequestValidator::Refused => error
      Rails.logger.info(error.message)
      show_error(error.key, :bad_request)
    end

    def application = @saml_request.saml_service_provider.application

    # Without a member, only the flag's setting for everyone counts.
    def saml_enabled? = Flipper.enabled?(:saml_idp, current_user)

    # The step that authenticate_user! would ask for, or nil.
    def unfinished_sign_in
      return "signed_out" unless current_user
      return "email_unverified" unless current_user.email_verified?

      "two_factor_missing" if current_user_session&.two_factor_setup_due?
    end

    # A passive request never shows a page to the member.
    def answer_passive_visitor
      return show_error(:unknown_request, :not_found) unless saml_enabled?

      deny("NoPassive", result: "refused", reason: unfinished_sign_in)
    end

    # An unfinished OAuth sign-in in this browser would win after the member
    # signs in (see ReturnAfterSignIn#take_destination), and the SAML app
    # would get no answer. This request is newer.
    def forget_older_sign_in
      session.delete(:oauth_return_to)
      session.delete(:oauth_client_id)
    end

    # Weave can't check a member's age without a birthday (see
    # Oauth::AuthorizationsController, which does the same).
    def birthday_needed? = current_user.birthday.nil? && application.requires_guardian_consent

    def ask_for_birthday
      return deny("NoPassive", result: "refused", reason: "birthday_missing") if @saml_request.is_passive

      session[:birthday_return_to] = request.fullpath
      redirect_to slack_onboarding_path, alert: "Please add your birthday to continue to #{application.name}."
    end

    def decide
      decision = AppAccess.explain(current_user, application)
      return deny("RequestDenied", result: "refused", reason: decision.reason) unless decision.permitted?

      answer(SuccessResponse.call(user: current_user, saml_request: @saml_request), result: "success", reason: decision.reason)
    end

    def deny(status, **log) = answer(DeniedResponse.call(saml_request: @saml_request, status:), **log)

    # Uses the request up, writes the log (only for a signed-in member), and
    # renders the page that posts the answer.
    def answer(saml_response, result:, reason:)
      return render(:reload) if fetched_by_script?

      answered = SamlRequest.transaction do
        @saml_request.consume!.tap do |consumed|
          next unless consumed && current_user

          SamlSignIn.create!(user: current_user, saml_service_provider: @saml_request.saml_service_provider,
                             request_id: @saml_request.request_id, result:, reason:)
        end
      end
      return show_error(:unknown_request, :not_found) unless answered

      @saml_response = saml_response
      response.headers["Cache-Control"] = "no-store"
      render :post
    end

    # Turbo follows the redirect after a sign-in form with fetch and puts the
    # result into the page that is open, which still has its own CSP and would
    # block the post. The reload page makes the browser load this URL itself.
    def fetched_by_script? = request.headers["Sec-Fetch-Dest"] == "empty"

    def show_error(key, status)
      @message = t(key, scope: "saml.errors")
      render :error, status:
    end

  end
end
