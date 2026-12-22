# frozen_string_literal: true

# One row each time staff see a member's sensitive details (see
# SensitiveDataAccess). The rows go with the member's account.
class CreateSensitiveDataAccesses < ActiveRecord::Migration[8.1]
  def change
    create_table :sensitive_data_accesses do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :admin, foreign_key: { to_table: :users, on_delete: :nullify }
      t.text :reason, null: false
      t.boolean :automatic, null: false, default: false
      t.datetime :created_at, null: false

      t.index [:user_id, :created_at]
    end
  end

end
