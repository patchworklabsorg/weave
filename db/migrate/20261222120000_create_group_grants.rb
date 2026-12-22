# frozen_string_literal: true

# Permissions on a group that a superadmin gives to a user or a group (see
# GroupGrant). They replace the manager role of a group membership.
#
# Each manager gets one manage_members grant, which includes view, with the
# expiry of the membership: an expired manager gets none. The role column
# stays until no running code reads it. After a rollback, that code reads the
# managers of today again: check them against the grants.
class CreateGroupGrants < ActiveRecord::Migration[8.1]
  def up
    create_table :group_grants do |t|
      t.references :group, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :grantee, polymorphic: true, null: false
      t.string :permission, null: false
      t.boolean :recursive, null: false, default: false
      t.datetime :expires_at
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index [:group_id, :grantee_type, :grantee_id, :permission], unique: true, name: "index_group_grants_uniqueness"
      t.check_constraint "permission IN ('view', 'manage_members', 'link_apps')", name: "group_grants_permission_known"
    end

    safety_assured do
      execute <<~SQL.squish
        INSERT INTO group_grants (group_id, grantee_type, grantee_id, permission, expires_at, created_by_id, created_at, updated_at)
        SELECT m.group_id, 'User', m.user_id, 'manage_members', m.expires_at, m.added_by_id, NOW(), NOW()
        FROM group_memberships m JOIN groups g ON g.id = m.group_id AND g.deleted_at IS NULL AND g.kind = 'manual'
        WHERE m.role = 'manager' AND (m.expires_at IS NULL OR m.expires_at > NOW())
      SQL
    end
  end

  def down
    drop_table :group_grants
  end

end
