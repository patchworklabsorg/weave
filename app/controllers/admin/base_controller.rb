# frozen_string_literal: true

# Every admin action must ask a policy in app/policies/admin (Pundit). An
# action that does not is an error, not a silent pass. That error comes after
# the action ran, so authorize in a before_action:
# spec/requests/admin_authorization_spec.rb checks each route for it.
class Admin::BaseController < ApplicationController
  include EnsureEnabled
  include KeyboardHints

  before_action :authenticate_user!
  before_action :require_admin
  after_action :verify_authorized

  layout "admin"

  keyboard_hint :back
  keyboard_hint :command_bar

  private

  # The panel has its own policies: authorize(@group) asks Admin::GroupPolicy,
  # not GroupPolicy.
  def authorize(record, query = nil, **) = super([:admin, record], query, **)

  def policy(record) = super([:admin, record])

  def policy_scope(scope, **) = super([:admin, scope], **)

  def require_admin
    return if current_user&.admin?

    redirect_to login_path, alert: "You are not authorized to access this page"
  end

  def user_not_authorized(error)
    path, message = refusal(error.query.to_sym)
    redirect_to path, alert: message
  end

  # Where a refused admin goes, and why, for the policy query that refused.
  # Controllers override it.
  def refusal(_query) = [admin_root_path, "You are not allowed to do that."]

end
