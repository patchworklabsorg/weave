# frozen_string_literal: true

# Who may do what with a member's OAuth app on /developer/apps (see
# DeveloperApps). The record is a Doorkeeper::Application, so name this policy
# with policy_class:.
#
# The owner and the collaborators share the app. Only the owner deletes it and
# picks the collaborators. Admins use /admin/oauth_applications.
class DeveloperAppPolicy < ApplicationPolicy
  # The page also turns developer mode on and shows invitations.
  def index? = user.present?

  def create? = user.present? && user.developer_mode

  def show? = create? && record.developed_by?(user)

  # An internal app can hold any scope, so its developers only look at it.
  def update? = show? && record.third_party?

  def rotate_secret? = update?

  def revoke_authorizations? = update?

  def activity? = show?

  def destroy? = update? && record.owned_by?(user)

  def manage_collaborators? = destroy?

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user&.developer_mode

      scope.where(owner_id: user.id).or(scope.where(id: user.developer_app_collaborations.accepted.select(:application_id)))
    end

  end

end
