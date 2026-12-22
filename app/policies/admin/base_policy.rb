# frozen_string_literal: true

# The base of the admin panel policies (app/policies/admin). The panel has its
# own policies because its rules differ from the member pages: GroupPolicy
# asks who manages a group, Admin::GroupPolicy asks who may open it in the
# panel.
#
# The policy user is always a User, as in ApplicationPolicy. An admin who
# impersonates a member acts as that member, so every rule here refuses them.
class Admin::BasePolicy < ApplicationPolicy
  private

  # The tiers include the ones above them: user < admin < superadmin < owner.
  def admin? = user.present? && user.admin?

  def superadmin? = user.present? && user.superadmin?

  def owner? = user.present? && user.owner?

  # Capabilities, separate from the tiers. The panel needs the admin role too.
  def identity_team? = admin? && user.identity_team

  def board? = admin? && user.is_board

  # The rows of an admin index. A plain admin sees every row, unless the
  # policy narrows it.
  class Scope < ApplicationPolicy::Scope
    def resolve = user&.admin? ? scope.all : scope.none

  end

end
