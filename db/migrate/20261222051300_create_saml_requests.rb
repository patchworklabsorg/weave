# frozen_string_literal: true

# One SAML AuthnRequest between the service provider's request and Weave's
# answer (see SamlRequest).
class CreateSamlRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :saml_requests do |t|
      t.string :handle, null: false, index: { unique: true }
      t.references :saml_service_provider, null: false, foreign_key: { on_delete: :cascade }
      t.string :request_id, null: false
      t.string :relay_state
      t.boolean :force_authn, null: false, default: false
      t.boolean :is_passive, null: false, default: false
      t.datetime :expires_at, null: false, index: true
      t.datetime :created_at, null: false
    end
  end

end
