# frozen_string_literal: true

# How Weave ends a member's session in an app (ApplicationRevoker), and the
# log of the calls (RevokerCall). See docs/SESSION_REVOKERS.md.
class CreateSessionRevokers < ActiveRecord::Migration[8.1]
  def change
    create_table :application_revokers do |t|
      t.references :application, null: false, index: { unique: true },
                                 foreign_key: { to_table: :oauth_applications, on_delete: :cascade }
      t.string :adapter, null: false
      t.string :url, null: false
      t.text :secret_ciphertext
      t.timestamps
    end

    create_table :revoker_calls do |t|
      t.references :application_revoker, null: false, index: false, foreign_key: { on_delete: :cascade }
      # Empty for a deleted account and for a test.
      t.references :app_sign_in, index: false, foreign_key: { on_delete: :nullify }
      t.string :reason, null: false
      t.string :status, null: false, default: "pending"
      t.string :subject
      t.text :email_ciphertext
      t.integer :attempts, null: false, default: 0
      t.datetime :last_attempt_at
      t.jsonb :response, null: false, default: {}
      t.timestamps
      t.index [:application_revoker_id, :created_at]
      t.index [:app_sign_in_id, :created_at]
      t.index :app_sign_in_id, unique: true, where: "status = 'pending'", name: "index_revoker_calls_one_pending_per_sign_in"
      t.index :created_at
    end
  end

end
