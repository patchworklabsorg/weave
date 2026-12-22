# frozen_string_literal: true

# Groups inside groups (docs/designs/nested-groups.md). group_nestings holds
# what people decide. group_closures and effective_group_memberships are
# derived from it and from group_memberships: only GroupGraph writes them.
#
# No nesting exists yet, so each group reaches only itself and each effective
# membership is a direct one. The SQL below is GroupGraph.rebuild_all! for
# that state, kept here so the migration does not depend on app code.
class CreateGroupGraphTables < ActiveRecord::Migration[8.1]
  def up
    create_table :group_nestings do |t|
      t.references :child_group, null: false, index: false, foreign_key: { to_table: :groups, on_delete: :cascade }
      t.references :parent_group, null: false, foreign_key: { to_table: :groups, on_delete: :cascade }
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index [:child_group_id, :parent_group_id], unique: true
    end

    create_table :group_closures do |t| # rubocop:disable Rails/CreateTableWithTimestamps
      t.references :ancestor, null: false, index: false, foreign_key: { to_table: :groups, on_delete: :cascade }
      t.references :descendant, null: false, foreign_key: { to_table: :groups, on_delete: :cascade }
      t.integer :depth, null: false
      t.index [:ancestor_id, :descendant_id], unique: true
    end

    create_table :effective_group_memberships do |t| # rubocop:disable Rails/CreateTableWithTimestamps
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :group, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.datetime :expires_at
      t.boolean :direct, null: false
      t.index [:user_id, :group_id], unique: true
      t.index [:group_id, :user_id]
      t.index [:expires_at]
    end

    safety_assured do
      execute <<~SQL.squish
        INSERT INTO group_closures (ancestor_id, descendant_id, depth)
        SELECT id, id, 0 FROM groups WHERE deleted_at IS NULL
      SQL
      execute <<~SQL.squish
        INSERT INTO effective_group_memberships (user_id, group_id, expires_at, direct)
        SELECT m.user_id, m.group_id, m.expires_at, TRUE
        FROM group_memberships m JOIN groups g ON g.id = m.group_id AND g.deleted_at IS NULL
      SQL
    end
  end

  def down
    drop_table :effective_group_memberships
    drop_table :group_closures
    drop_table :group_nestings
  end

end
