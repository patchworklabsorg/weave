# frozen_string_literal: true

# GroupGrant replaced the manager role (20261222135000). No running code may
# read the column any more: deploy that release to production before this one.
# A rollback brings the column back empty, so the managers stay in GroupGrant.
class DropRoleFromGroupMemberships < ActiveRecord::Migration[8.1]
  def change
    safety_assured { remove_column :group_memberships, :role, :string, null: false, default: "member" }
  end

end
