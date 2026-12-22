# frozen_string_literal: true

# Removing a member. Anyone who manages the members of a manual group may do
# it. Rows that the system group sync owns are never removed by hand.
#
# A person keeps the GroupGrant they hold themselves, so managers can't push
# each other out: only a superadmin ends a grant. But a person who held a
# permission or a patch role through this group loses it with the membership.
class Group::MembershipPolicy < ApplicationPolicy
  def destroy? = record.manual? && GroupPermissions.can?(user, :manage_members, record.group)

end
