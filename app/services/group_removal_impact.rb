# frozen_string_literal: true

# What the active members of a group lose when they leave it, or when the group
# is deleted. The confirm boxes on the group pages show it (see
# GroupRemovalHelper).
#
# A member loses what only this group gives them. For apps and app roles that is
# also what the groups above it give (see GroupGraph), unless another group of
# the member is inside those too. A delete also reaches the members of the
# groups inside it.
# - apps: restricted apps with no other grant or role for the member. It
#   compares grants only: AppAccess can also refuse the member for another
#   reason, such as a missing identity verification.
# - app_roles and patch_roles: roles with no other assignment for the member,
#   the same rule as ApplicationRole.held_by and PatchRole.held_by.
# - code_of_conduct_waiver: the member never accepted the code of conduct, and
#   no other group waives it (see User#code_of_conduct_required?).
#
# It reads each table once for the whole group, so a page can ask about every
# member without a query per row.
class GroupRemovalImpact
  Loss = Data.define(:apps, :app_roles, :patch_roles, :code_of_conduct_waiver)

  # viewer: the signed-in user who sees the confirm box.
  def initialize(group, viewer:)
    @group = group
    @viewer = viewer
    @app_visible = {}
  end

  # What one user loses. Empty for a user with no active membership: an expired
  # one grants nothing.
  def for_user(user_id)
    return Loss.new(apps: [], app_roles: [], patch_roles: [], code_of_conduct_waiver: false) unless member_ids.include?(user_id)

    loss(user_id, kept: closures.values_at(*other_groups[user_id]).flatten)
  end

  # One Loss for each person in the group, also through a group inside it, for a
  # delete of the group. The groups inside it then lose their way up through it.
  def for_all
    parents = GroupNesting.where.not(parent_group_id: @group.id).pluck(:child_group_id, :parent_group_id).group_by(&:first)
    above = Hash.new do |found, group_id|
      found[group_id] = [group_id, *parents.fetch(group_id, []).flat_map { |_, parent_id| found[parent_id] }].uniq
    end
    everyone_in_ids.map { |user_id| loss(user_id, kept: other_groups[user_id].flat_map { |group_id| above[group_id] }) }
  end

  # Whether the confirm box may name the app. An admin sees every app in the
  # admin panel. A manager sees the apps they can use, and the apps whose
  # access requests they decide.
  def app_visible?(application)
    @app_visible.fetch(application.id) do |id|
      @app_visible[id] = @viewer.admin? ||
                         managed_ids.include?(application.access_request_group_id) ||
                         AppAccess.permitted?(@viewer, application)
    end
  end

  # Only an admin learns who has not accepted the code of conduct.
  def waiver_visible? = @viewer.admin?

  # Whether the user holds a permission on the group of their own (GroupGrant).
  # It is not part of the membership, so it outlives it.
  def keeps_permission?(user_id)
    @permitted_ids ||= GroupGrant.active.covering(@group).where(grantee_type: "User").pluck(:grantee_id).to_set
    @permitted_ids.include?(user_id)
  end

  private

  # `kept`: the groups whose apps the user still gets. Patch roles and the
  # waiver come from the user's own memberships only.
  def loss(user_id, kept:)
    lost = lambda do |holders, group_ids|
      holders.nil? || (holders.exclude?(["User", user_id]) && group_ids.none? { |group_id| holders.include?(["Group", group_id]) })
    end
    reached = kept.to_set
    direct = member_ids.include?(user_id)

    Loss.new(
      apps: restricted_apps.select { |app| lost.call(app_holders[app.id], reached) },
      app_roles: app_roles.select { |role| lost.call(app_role_holders[role.id], reached) },
      patch_roles: direct ? patch_roles.select { |role| lost.call(patch_role_holders[role.id], other_groups[user_id]) } : [],
      code_of_conduct_waiver: waiver_lost_ids.include?(user_id)
    )
  end

  # The groups whose access requests the viewer decides.
  def managed_ids = @managed_ids ||= GroupPermissions.groups(@viewer, :manage_members).pluck(:id).to_set

  # The group and the groups above it: what gives its members apps.
  def giving_ids = @giving_ids ||= GroupClosure.where(descendant_id: @group.id).pluck(:ancestor_id)

  def everyone_in_ids = @everyone_in_ids ||= @group.effective_memberships.active.pluck(:user_id)

  # { group_id => [itself and every group above it] }
  def closures
    @closures ||= GroupClosure.where(descendant_id: other_groups.values.flatten.uniq).pluck(:descendant_id, :ancestor_id)
                              .group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end

  def member_ids = @member_ids ||= @group.memberships.active.pluck(:user_id).to_set

  # The other groups that each person is a member of: { user_id => [group_id, ...] }.
  def other_groups
    @other_groups ||= Group::Membership.active.where(user_id: everyone_in_ids).where.not(group_id: @group.id)
                                       .pluck(:user_id, :group_id)
                                       .each_with_object(Hash.new { [] }) { |(user_id, group_id), found| found[user_id] += [group_id] }
  end

  def restricted_apps
    @restricted_apps ||= begin
      granted = ApplicationAccessGrant.where(grantee_type: "Group", grantee_id: giving_ids).select(:application_id)
      apps = Doorkeeper::Application.where(id: granted).or(Doorkeeper::Application.where(id: app_roles.map(&:application_id)))
      apps.order(:name).select { |app| AppAccess.restricted?(app) }
    end
  end

  def app_roles
    @app_roles ||= ApplicationRole.where(id: ApplicationRoleAssignment.where(assignee_type: "Group", assignee_id: giving_ids).select(:role_id))
                                  .includes(:application).order(:name).to_a
  end

  def patch_roles
    @patch_roles ||= PatchRole.where(id: @group.patch_role_assignments.select(:role_id)).includes(:patch).order(:name).to_a
  end

  # Who gets into each app: { application_id => Set[[type, id], ...] }. Any
  # role in the app lets its holder in, not only the roles of this group.
  def app_holders
    @app_holders ||= begin
      ids = restricted_apps.map(&:id)
      holders(
        ApplicationAccessGrant.where(application_id: ids).pluck(:application_id, :grantee_type, :grantee_id) +
        ApplicationRoleAssignment.joins(:role).where(application_roles: { application_id: ids })
                                 .pluck("application_roles.application_id", :assignee_type, :assignee_id)
      )
    end
  end

  def app_role_holders
    @app_role_holders ||= holders(ApplicationRoleAssignment.where(role: app_roles).pluck(:role_id, :assignee_type, :assignee_id))
  end

  def patch_role_holders
    @patch_role_holders ||= holders(PatchRoleAssignment.where(role: patch_roles).pluck(:role_id, :assignee_type, :assignee_id))
  end

  def holders(rows) = rows.group_by(&:first).transform_values { |list| list.to_set { |row| row.drop(1) } }

  def waiver_lost_ids
    @waiver_lost_ids ||= if @group.waives_code_of_conduct
                           waived_elsewhere = Group::Membership.active.where.not(group_id: @group.id).joins(:group)
                                                               .where(groups: { waives_code_of_conduct: true }).select(:user_id)
                           User.where(id: member_ids.to_a, slack_coc_accepted_at: nil, code_of_conduct_exempt: false)
                               .where.not(id: waived_elsewhere).ids.to_set
                         else
                           Set.new
                         end
  end

end
