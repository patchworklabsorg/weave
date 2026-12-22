# frozen_string_literal: true

# Removing a member. Anyone who manages the members of a manual group may do
# it. Rows that the system group sync owns are never removed by hand.
#
# Losing a membership takes no GroupGrant away, so managers can't push each
# other out: only a superadmin ends a grant.
class Group::MembershipPolicy < ApplicationPolicy
  def destroy? = record.manual? && GroupPermissions.can?(user, :manage_members, record.group)

end
