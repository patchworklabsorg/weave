# frozen_string_literal: true

# The SAML side of an app: one row for each oauth_applications row that signs
# members in through SAML 2.0 (see SamlServiceProvider).
class CreateSamlServiceProviders < ActiveRecord::Migration[8.1]
  def change
    create_table :saml_service_providers do |t|
      t.references :oauth_application, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.string :entity_id, null: false, index: { unique: true }
      t.string :acs_url, null: false
      t.string :attribute_keys, array: true, null: false, default: []
      t.boolean :enabled, null: false, default: true

      t.timestamps
    end
  end

end
