# frozen_string_literal: true

class CreateTwoFactorTables < ActiveRecord::Migration[8.1]
  def change
    create_table :user_totps do |t|
      t.references :user, null: false, foreign_key: true, index: { unique: true }
      t.text :secret_ciphertext, null: false
      # Empty until the member proves that the app works.
      t.datetime :verified_at
      # The time step of the newest accepted code. A code works once.
      t.datetime :last_used_at
      t.timestamps
    end

    create_table :user_backup_codes do |t|
      t.references :user, null: false, foreign_key: true
      t.string :code_digest, null: false
      # Empty while a new set waits for the member to confirm it.
      t.datetime :activated_at
      t.datetime :used_at
      t.timestamps
    end

    create_table :login_attempts do |t|
      t.references :user, null: false, foreign_key: true
      t.references :user_session, foreign_key: { on_delete: :nullify }
      t.string :aasm_state, null: false, default: "incomplete"
      # When each factor was verified, for example {"email": "2026-12-22T04:00:00Z"}.
      t.jsonb :authentication_factors, null: false, default: {}
      # SHA-256 of the token in the browser that started the attempt.
      t.string :browser_token_digest, null: false
      t.datetime :expires_at, null: false
      t.timestamps
    end
  end

end
