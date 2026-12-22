# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261222100000_add_purpose_to_groups")

# The backfill: a group that an app reads, and every system group, becomes an
# access group. The rest are teams.
RSpec.describe AddPurposeToGroups do
  def migrate(direction) = ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }

  after { Group.reset_column_information }

  it "makes linked and system groups access groups and the rest teams" do
    granted = create(:group)
    create(:application_access_grant, grantee: granted)
    assigned = create(:group)
    create(:application_role_assignment, assignee: assigned)
    system = create(:group, :system)
    unlinked = create(:group)

    migrate(:down)
    migrate(:up)

    purposes = Group.connection.select_rows("SELECT id, purpose FROM groups").to_h
    expect(purposes.values_at(granted.id, assigned.id, system.id)).to all(eq("access"))
    expect(purposes[unlinked.id]).to eq("team")
  end
end
