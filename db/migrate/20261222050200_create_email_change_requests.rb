# frozen_string_literal: true

# A member's request to change their primary email. The old address approves
# it first, then the new address confirms it (see EmailChangeRequest).
class CreateEmailChangeRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :email_change_requests do |t|
      t.references :user, null: false, foreign_key: true
      t.text :old_email_ciphertext, null: false
      t.text :new_email_ciphertext, null: false
      t.text :old_email_token_ciphertext, null: false
      t.string :old_email_token_bidx, null: false
      t.text :new_email_token_ciphertext
      t.string :new_email_token_bidx
      t.string :requested_from_ip
      t.datetime :old_email_verified_at
      t.datetime :new_email_verified_at
      t.datetime :completed_at
      t.datetime :cancelled_at
      t.datetime :expires_at, null: false

      t.timestamps
    end

    add_index :email_change_requests, :old_email_token_bidx, unique: true
    add_index :email_change_requests, :new_email_token_bidx, unique: true
  end

end
