# frozen_string_literal: true

# The typed activity events of the public_activity gem (see AdminActivity):
# what an admin did to a user, and why. PaperTrail keeps the field-level diff.
# An event outlives both accounts, so either link can be empty.
class CreateActivities < ActiveRecord::Migration[8.1]
  def change
    create_table :activities do |t|
      t.references :trackable, polymorphic: true
      t.references :owner, polymorphic: true
      t.references :recipient, polymorphic: true, index: false
      t.string :key, null: false
      t.jsonb :parameters, null: false, default: {}

      t.timestamps
    end
  end

end
