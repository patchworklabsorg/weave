# frozen_string_literal: true

# Fresh proof of identity on a session, and the emailed code that can give it
# (see SessionStepUp).
class AddStepUpToUserSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :user_sessions, :last_step_up_at, :datetime
    add_column :user_sessions, :last_step_up_action, :string
    add_column :user_sessions, :step_up_code_digest, :string
    add_column :user_sessions, :step_up_code_sent_at, :datetime
    add_column :user_sessions, :step_up_code_attempts, :integer, null: false, default: 0
  end

end
