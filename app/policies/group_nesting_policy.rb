# frozen_string_literal: true

# Putting a group inside another one, and taking it out. It decides who counts
# as a member of the parent, so it can open apps.
#
# A superadmin does it anywhere. A group manager does it between teams only:
# they must manage the parent, the child and every group inside the child.
# What is directly inside an access group, or inside a team that holds
# permissions on other groups, is for superadmins alone. A manager's team can be
# inside an access group, and then a team they put in it gets that access too.
# They could already add the same people to their team one by one.
#
# New nestings wait for the group_nesting flag. A superadmin can always take a
# group out, so turning the flag off never leaves someone stuck inside.
class GroupNestingPolicy < ApplicationPolicy
  def create? = user.present? && Flipper.enabled?(:group_nesting, user) && may_nest?

  def destroy? = user.present? && (user.superadmin? || create?)

  private

  def may_nest?
    return true if user.superadmin?
    return false if !record.parent_group.purpose_team? || record.parent_group.passes_on_grants?

    needed = GroupClosure.where(ancestor_id: record.child_group_id).pluck(:descendant_id) | [record.child_group_id, record.parent_group_id]
    (needed - GroupPermissions.groups(user, :manage_members).ids).empty?
  end

end
