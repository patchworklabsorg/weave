# frozen_string_literal: true

# The digital ID path of verification (see DigitalIdProvider and
# docs/KYC.md, "Digital ID"). An outside provider checks the member's ID, so
# Weave gets no image. Weave keeps only the name of the provider and the id of
# the session at the provider, never a value from the ID.
class AddDigitalIdToVerifications < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    # New nullable columns only: no table rewrite.
    safety_assured do
      change_table :verifications, bulk: true do |t|
        t.string :digital_id_provider
        t.string :digital_id_session_id
        t.datetime :digital_id_deleted_at
      end
    end
    add_index :verifications, :digital_id_session_id, unique: true, algorithm: :concurrently
  end

end
