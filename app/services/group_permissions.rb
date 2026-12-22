# frozen_string_literal: true

# Who may do what with a group (see GroupGrant). A superadmin may do
# everything. A plain admin gets nothing from being an admin.
#
# System groups follow user attributes, so nobody manages their members by
# hand, whatever a grant on a group above them says.
module GroupPermissions
  # The grants that give each permission.
  GIVEN_BY = {
    view: %w[view manage_members],
    manage_members: %w[manage_members],
    link_apps: %w[link_apps]
  }.freeze

  module_function

  def can?(user, permission, group)
    return false unless user && group
    return false if permission == :manage_members && !group.manual?

    user.superadmin? || grants(permission).covering(group).held_by(user).exists?
  end

  # The groups on which the user holds the permission through a grant. A
  # superadmin's extra reach is not in it.
  def groups(user, permission)
    held = grants(permission).held_by(user)
    inside = GroupClosure.where(ancestor_id: held.where(recursive: true).select(:group_id)).select(:descendant_id)
    found = Group.where(id: held.select(:group_id)).or(Group.where(id: inside))
    permission == :manage_members ? found.manual : found
  end

  # The people who hold the permission on the group through a grant.
  def holders(permission, group)
    given = grants(permission).covering(group)
    members = EffectiveGroupMembership.for_readers.where(group_id: given.where(grantee_type: "Group").select(:grantee_id))
    User.where(id: given.where(grantee_type: "User").select(:grantee_id)).or(User.where(id: members.select(:user_id)))
  end

  def grants(permission) = GroupGrant.active.where(permission: GIVEN_BY.fetch(permission))
end
