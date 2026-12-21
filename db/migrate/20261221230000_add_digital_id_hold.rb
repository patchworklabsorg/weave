# frozen_string_literal: true

# What a digital ID attempt waits for after the provider approved the ID (see
# Verification::DIGITAL_ID_HOLDS), and the guardian's choice of a call over
# their own ID check (see GuardianIdCheck). An attempt from before has no hold
# and keeps its call.
class AddDigitalIdHold < ActiveRecord::Migration[8.1]
  def change
    add_column :verifications, :digital_id_hold, :string
    add_column :guardian_consents, :call_preferred_at, :datetime
  end

end
