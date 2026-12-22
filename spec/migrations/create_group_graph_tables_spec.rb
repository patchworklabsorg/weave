# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261222110000_create_group_graph_tables")

# The derived tables must start with what the direct memberships gave, so no
# app sees another groups, roles or patches claim on the day of the migration.
RSpec.describe CreateGroupGraphTables do
  def migrate(direction) = ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }

  # The claims as main computed them before this change: direct memberships.
  def direct_claims(user, app)
    group_ids = user.active_group_memberships.pluck(:group_id)
    role_ids = ApplicationRoleAssignment.where(assignee: user).or(ApplicationRoleAssignment.where(assignee_type: "Group", assignee_id: group_ids)).select(:role_id)
    { groups: AppAccess.linked_groups(app).where(id: group_ids).order(:slug).pluck(:slug),
      roles: ApplicationRole.for_application(app).where(id: role_ids).order(:key).pluck(:key)
}
  end

  def claims(user, app) = { groups: AppAccess.group_slugs(user, app), roles: AppAccess.role_keys(user, app) }

  it "gives every user the same claims for every app as before" do # rubocop:disable RSpec/ExampleLength
    users = create_list(:user, 3, :verified)
    apps = create_list(:oauth_application, 2)
    linked, by_role, unlinked = create_list(:group, 3)
    create(:application_access_grant, application: apps.first, grantee: linked)
    create(:application_role_assignment, role: create(:application_role, application: apps.last), assignee: by_role)
    create(:application_role_assignment, role: create(:application_role, application: apps.last), assignee: users.last)
    [linked, by_role, unlinked].each { |group| create(:group_membership, group:, user: users.first) }
    lapsed = create(:group_membership, group: linked, user: users.second, expires_at: 1.hour.from_now)
    deleted = create(:group_membership, user: users.second).group
    deleted.destroy

    migrate(:down)
    migrate(:up)

    travel_to(lapsed.expires_at + 1.minute) do
      users.product(apps).each { |user, app| expect(claims(user, app)).to eq(direct_claims(user, app)) }
      expect(claims(users.first, apps.first)[:groups]).to eq([linked.slug])
      expect(claims(users.second, apps.first)[:groups]).to be_empty
    end
    expect(GroupGraph.rebuild_all!).to be_empty
  end
end
