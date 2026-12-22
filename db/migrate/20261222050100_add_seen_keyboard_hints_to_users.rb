# frozen_string_literal: true

# The keyboard hints a person pressed "Got it" on (see KeyboardHints).
class AddSeenKeyboardHintsToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :seen_keyboard_hints, :string, array: true, default: [], null: false
  end

end
