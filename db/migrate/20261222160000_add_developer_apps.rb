# frozen_string_literal: true

# Members make their own OAuth apps (see DeveloperApps): the developer_mode
# switch on the account, the owner of an app, and its collaborators.
class AddDeveloperApps < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :developer_mode, :boolean, null: false, default: false

    # oauth_applications holds a few dozen rows, so the index and the foreign
    # key take no time and block nothing.
    safety_assured do
      add_reference :oauth_applications, :owner, foreign_key: { to_table: :users, on_delete: :nullify }, index: true
    end

    create_table :developer_app_collaborators do |t|
      t.references :application, null: false, foreign_key: { to_table: :oauth_applications, on_delete: :cascade }, index: false
      t.references :user, foreign_key: { on_delete: :cascade }
      t.references :invited_by, foreign_key: { to_table: :users, on_delete: :nullify }
      # Encrypted with Lockbox. The blind index finds a whole address.
      t.text :email_ciphertext, null: false
      t.string :email_bidx, null: false
      t.string :status, null: false, default: "pending"
      t.datetime :invited_at, null: false
      t.datetime :accepted_at

      t.timestamps
    end

    add_index :developer_app_collaborators, [:application_id, :email_bidx], unique: true, name: "index_developer_app_collaborators_one_per_email"
    add_index :developer_app_collaborators, [:application_id, :user_id], unique: true, where: "status = 'accepted'",
                                                                         name: "index_developer_app_collaborators_one_accepted"
    add_index :developer_app_collaborators, :email_bidx
  end

end
