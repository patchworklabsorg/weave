# frozen_string_literal: true

class AddSecondFactorAtToUserSessions < ActiveRecord::Migration[8.1]
  def change
    add_column :user_sessions, :second_factor_at, :datetime
  end

end
