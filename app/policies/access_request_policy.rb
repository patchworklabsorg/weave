# frozen_string_literal: true

# Who may ask for access and who may decide.
#
# A member asks only for themselves. A manager of the request's group decides,
# or a superadmin. Nobody decides their own request.
class AccessRequestPolicy < ApplicationPolicy
  def create? = user.present? && record.user_id == user.id

  def approve? = decide?

  def deny? = decide?

  def decide?
    return false unless user && record.pending? && record.user_id != user.id

    GroupPermissions.can?(user, :manage_members, record.group)
  end

  # The requests a user may decide: those for groups they manage, or every
  # request for a superadmin.
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user
      return scope.all if user.superadmin?

      scope.where(group_id: GroupPermissions.groups(user, :manage_members).select(:id))
    end

  end

end
