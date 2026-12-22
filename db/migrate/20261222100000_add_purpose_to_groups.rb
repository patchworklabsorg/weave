# frozen_string_literal: true

# A group is a team (the org chart) or an access group (who may use an app).
# Apps link only to access groups. See docs/designs/nested-groups.md.
#
# Every system group and every group that an app already links to becomes an
# access group, so no app sees a change. The rest are teams, which is also the
# default: a team gives no app access by itself.
class AddPurposeToGroups < ActiveRecord::Migration[8.1]
  def up
    # groups holds a few dozen rows, so the backfill and the check take no time.
    safety_assured do
      add_column :groups, :purpose, :string, null: false, default: "team"
      execute <<~SQL.squish
        UPDATE groups SET purpose = 'access'
        WHERE kind = 'system'
           OR id IN (SELECT grantee_id FROM application_access_grants WHERE grantee_type = 'Group')
           OR id IN (SELECT assignee_id FROM application_role_assignments WHERE assignee_type = 'Group')
      SQL
      add_check_constraint :groups, "purpose IN ('team', 'access')", name: "groups_purpose_known"
      add_check_constraint :groups, "kind <> 'system' OR purpose = 'access'", name: "groups_system_is_access"
    end
  end

  def down
    remove_check_constraint :groups, name: "groups_system_is_access"
    remove_check_constraint :groups, name: "groups_purpose_known"
    remove_column :groups, :purpose
  end

end
