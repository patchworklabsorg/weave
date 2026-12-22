# frozen_string_literal: true

# Who may see and manage a group outside the admin panel (GroupsController).
# GroupPermissions answers it from the grants on the group. People who manage
# members also decide the access requests. System groups follow user
# attributes, so nobody manages them by hand.
class GroupPolicy < ApplicationPolicy
  def index? = user.present?

  def show? = GroupPermissions.can?(user, :view, record)

  def manage? = GroupPermissions.can?(user, :manage_members, record)

  # A sponsored project group waives the code of conduct or the Slack for its
  # members, and a group that holds a patch role or a GroupGrant gives it to
  # every member. So only a superadmin adds people to these (see Group).
  def add_member?
    return false unless manage?

    user.superadmin? || !(record.waives_code_of_conduct || record.waives_slack || record.held_privilege)
  end

  # An approved request adds a member too, but waivers don't matter here: the
  # person asked for the app.
  def approve_requests? = manage? && (user.superadmin? || !record.held_privilege)

  # The groups listed on /groups: the ones the user may see.
  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless user

      scope.where(id: GroupPermissions.groups(user, :view).select(:id))
    end

  end

end
