# frozen_string_literal: true

# The SAML sign-in log: one row for each answer to a signed-in member (see
# SamlSignIn).
class CreateSamlSignIns < ActiveRecord::Migration[8.1]
  def change
    create_table :saml_sign_ins do |t|
      t.references :user, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.references :saml_service_provider, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :request_id, null: false
      t.string :result, null: false
      t.string :reason
      t.datetime :created_at, null: false

      t.index [:user_id, :created_at]
      t.index [:saml_service_provider_id, :created_at]
      # The retention sweep (DataRetention::Sweeps).
      t.index :created_at
    end
  end

end
