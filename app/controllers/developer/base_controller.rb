# frozen_string_literal: true

# The base of the self-serve developer pages (see DeveloperApps).
#
# An app acts with the authority of its owner, and its secret is shown to the
# person who makes it. So an admin who impersonates a member only looks.
class Developer::BaseController < ApplicationController
  before_action :refuse_while_impersonating, unless: -> { request.get? || request.head? }
  after_action :verify_authorized

  private

  def user_not_authorized
    redirect_to developer_apps_path, alert: "You are not allowed to do that."
  end

  def refuse_while_impersonating
    return unless impersonating?

    redirect_to developer_apps_path, alert: "You can't change developer apps while impersonating a user."
  end

  # An app the member does not manage is a 404.
  def find_app(id)
    policy_scope(Doorkeeper::Application, policy_scope_class: DeveloperAppPolicy::Scope).find_by_public_param!(id)
  end

  def authorize_app(application, query = nil) = authorize(application, query, policy_class: DeveloperAppPolicy)

  def app_policy(application) = DeveloperAppPolicy.new(current_user, application)
  helper_method :app_policy

end
