# frozen_string_literal: true

# App owners link access groups to their app (see AppOwner). An app can also
# choose the names it sees in the groups claim (see AppGroupName). No app uses
# names until someone turns them on, so no claim changes here.
class CreateAppOwnersAndGroupNames < ActiveRecord::Migration[8.1]
  def change
    create_table :app_owners do |t|
      t.references :application, null: false, index: false, foreign_key: { to_table: :oauth_applications, on_delete: :cascade }
      t.references :user, null: false, foreign_key: { on_delete: :cascade }
      t.references :created_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.timestamps
      t.index [:application_id, :user_id], unique: true
    end

    create_table :app_group_names do |t|
      t.references :application, null: false, index: false, foreign_key: { to_table: :oauth_applications, on_delete: :cascade }
      t.references :group, null: false, foreign_key: { on_delete: :cascade }
      t.string :claim_name, null: false
      t.timestamps
      t.index [:application_id, :group_id], unique: true
      t.index [:application_id, :claim_name], unique: true
    end

    add_column :oauth_applications, :uses_group_claim_names, :boolean, null: false, default: false
  end

end
