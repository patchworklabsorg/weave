# frozen_string_literal: true

module Oauth
  # Doorkeeper's authorization endpoint, with one addition: the consent forms
  # are allowed to submit their way to the client's registered redirect URI.
  #
  # The CSP form-action rule and the source of the origins are in
  # OauthClientRedirectOrigins. Without this allowance, consent fails without a
  # sign of it on the server: Rails logs the 302 to the client, but Chrome and
  # Safari refuse that hop, so the client never gets the code and the Authorize
  # button seems to do nothing. Firefox does not check redirects, so a test in
  # Firefox alone does not show the problem. Doorkeeper has already checked the
  # redirect_uri parameter against the registered list.
  #
  # It also refuses users who may not use a restricted app (see AppAccess).
  # The check runs after sign-in and before consent, for both the consent
  # screen and the consent POST, so a previously approved app can't skip it.
  # The user sees a Weave page instead of a redirect to the client with
  # `error=access_denied`: the client can't grant access, and Weave can say who
  # to ask. A user who only lacks the code of conduct is sent to accept it, and
  # comes back here afterwards (see SlackOnboardingController). A member under
  # 18 without a guardian's consent is sent to ask for it.
  class AuthorizationsController < Doorkeeper::AuthorizationsController
    # Doorkeeper's controllers don't inherit from ApplicationController, so
    # consent given while an admin impersonates the user is recorded here.
    include RecordsImpersonationActions
    # Times on the consent pages in the viewer's zone.
    include ViewerTimeZone
    include OauthClientRedirectOrigins

    before_action :require_app_access, only: [:new, :create] # rubocop:disable Rails/LexicallyScopedActionFilter -- both are defined by Doorkeeper::AuthorizationsController

    content_security_policy do |policy|
      policy.form_action(:self, *redirect_origins_for(pre_auth.client&.application))
    end

    private

    def require_app_access
      # PreAuthorization finds the client only while it validates, so validate
      # first. A request that is not valid is Doorkeeper's error to report.
      return unless pre_auth.authorizable?

      application = pre_auth.client.application

      # Weave can't check a member's age without a birthday. Ask for it, then
      # come back here (see BirthdaysController). Tokens already issued keep
      # working, so members are asked when they next sign in to an app.
      if current_resource_owner.birthday.nil? && application.requires_guardian_consent && request.get?
        session[:birthday_return_to] = request.fullpath
        redirect_to slack_onboarding_path, alert: "Please add your birthday to continue to #{application.name}."
        return
      end

      decision = AppAccess.explain(current_resource_owner, application)
      return if decision.permitted?

      # Consent comes from the guardian later, so there is no way back here to
      # remember: the consent page shows where the request stands.
      if decision.reason == :guardian_consent && request.get?
        redirect_to guardian_consent_request_path, alert: "A parent or guardian must give consent before you can use #{application.name}."
        return
      end

      if decision.reason == :code_of_conduct && request.get?
        session[:code_of_conduct_return_to] = request.fullpath
        redirect_to slack_onboarding_path, alert: "Please accept the Code of Conduct to continue to #{application.name}."
        return
      end

      # Ahoy drops requests it takes for bots, so the log line is the record
      # that is always kept.
      Rails.logger.info("OAuth access denied: user=#{current_resource_owner.p_id} application=#{application.uid}")
      ahoy.track "OAuth access denied", application_uid: application.uid, user_id: current_resource_owner.id
      @application = application
      @decision = decision
      # A member may ask the app's group managers for access from this page
      # (see AccessRequests).
      @pending_request = AccessRequests.pending_for(current_resource_owner, application)
      @access_request = AccessRequest.new(user: current_resource_owner, application:) if AccessRequests.requestable?(current_resource_owner, application)
      render "doorkeeper/authorizations/access_denied", status: :forbidden
    end

  end
end
