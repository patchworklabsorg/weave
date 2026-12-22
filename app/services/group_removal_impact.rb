# frozen_string_literal: true

# What the active members of a group lose when they leave it, or when the group
# is deleted. The confirm boxes on the group pages show it (see
# GroupRemovalHelper).
#
# A member loses what only this group gives them:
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

    kept_by = [["User", user_id], *other_groups.fetch(user_id, []).map { |group_id| ["Group", group_id] }]
    lost = ->(holders) { holders.nil? || kept_by.none? { |holder| holders.include?(holder) } }

    Loss.new(
      apps: restricted_apps.select { |app| lost.call(app_holders[app.id]) },
      app_roles: app_roles.select { |role| lost.call(app_role_holders[role.id]) },
      patch_roles: patch_roles.select { |role| lost.call(patch_role_holders[role.id]) },
      code_of_conduct_waiver: waiver_lost_ids.include?(user_id)
    )
  end

  # One Loss for each active member, for a delete of the group.
  def for_all = member_ids.map { |user_id| for_user(user_id) }

  # Whether the confirm box may name the app. An admin sees every app in the
  # admin panel. A manager sees the apps they can use, and the apps whose
  # access requests they decide.
  def app_visible?(application)
    @app_visible.fetch(application.id) do |id|
      @app_visible[id] = @viewer.admin? ||
                         @viewer.managed_groups.exists?(id: application.access_request_group_id) ||
                         AppAccess.permitted?(@viewer, application)
    end
  end

  # Only an admin learns who has not accepted the code of conduct.
  def waiver_visible? = @viewer.admin?

  private

  def member_ids = @member_ids ||= @group.memberships.active.pluck(:user_id).to_set

  # The other active groups of each member: { user_id => [group_id, ...] }.
  def other_groups
    @other_groups ||= Group::Membership.active.where(user_id: member_ids.to_a).where.not(group_id: @group.id)
                                       .pluck(:user_id, :group_id).group_by(&:first).transform_values { |rows| rows.map(&:last) }
  end

  def restricted_apps
    @restricted_apps ||= begin
      granted = @group.application_access_grants.select(:application_id)
      apps = Doorkeeper::Application.where(id: granted).or(Doorkeeper::Application.where(id: app_roles.map(&:application_id)))
      apps.order(:name).select { |app| AppAccess.restricted?(app) }
    end
  end

  def app_roles
    @app_roles ||= ApplicationRole.where(id: @group.application_role_assignments.select(:role_id))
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
