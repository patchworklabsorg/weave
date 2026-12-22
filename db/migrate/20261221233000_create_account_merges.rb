# frozen_string_literal: true

# A merge of one account into another (see AccountMerges). A completed row is
# also the alias of the merged account: its old Weave ID leads to the survivor.
class CreateAccountMerges < ActiveRecord::Migration[8.1]
  def change
    create_table :account_merges do |t|
      t.references :survivor, null: false, foreign_key: { to_table: :users, on_delete: :cascade }
      # No foreign key: the merged account is gone after the merge, and its id
      # still finds its PaperTrail rows.
      t.bigint :merged_user_id, null: false
      t.string :merged_p_id, null: false
      t.string :status, null: false, default: "pending"
      t.text :reason, null: false
      t.references :requested_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.references :completed_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :survivor_confirmed_at
      t.datetime :merged_confirmed_at
      t.datetime :expires_at, null: false
      t.datetime :completed_at
      t.jsonb :summary, null: false, default: {}
      t.timestamps
    end
    add_index :account_merges, :merged_user_id
    add_index :account_merges, :merged_user_id, unique: true, where: "status = 'pending'",
                                                name: "index_account_merges_one_pending"
    add_index :account_merges, :merged_p_id, unique: true, where: "status = 'completed'",
                                             name: "index_account_merges_one_alias"
  end

end
