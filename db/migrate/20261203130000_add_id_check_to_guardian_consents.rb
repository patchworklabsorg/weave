# frozen_string_literal: true

# The guardian's ID check (see GuardianIdCheck and docs/KYC.md, "Digital
# ID"). The digital ID provider checks the guardian's ID after the consent,
# so a member under 18 needs no call. Weave keeps the session id until the
# result, the result, and the time of a pass. It keeps no value from the ID.
class AddIdCheckToGuardianConsents < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  def change
    # New columns only, and the default is a constant: no table rewrite.
    safety_assured do
      change_table :guardian_consents, bulk: true do |t|
        t.string :digital_id_provider
        t.string :digital_id_session_id
        t.datetime :digital_id_started_at
        t.integer :digital_id_checks, default: 0, null: false
        t.datetime :digital_id_deleted_at
        t.string :id_check_result
        t.datetime :id_checked_at
      end
    end
    add_index :guardian_consents, :digital_id_session_id, unique: true, algorithm: :concurrently
  end

end
