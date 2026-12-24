# frozen_string_literal: true

# The last step of the encryption of users and email_addresses (EncryptUserPii).
# The models have ignored these columns since then.
#
# There is no check for "plain text and no ciphertext": a member who cleared a
# phone number or birthday after the encryption has exactly that, and it is
# right. EncryptUserPii filled every row in one transaction, and the NOT NULL
# on email_ciphertext proves that it ran.
class DropPlaintextPiiColumns < ActiveRecord::Migration[8.1]
  COLUMNS = {
    users:           { email: :string, phone_number: :string, slack_phone: :string, birthday: :date, slack_birthday: :date },
    email_addresses: { email: :string }
  }.freeze

  # The unique index on each email goes with its column.
  def up
    safety_assured do
      COLUMNS.each { |table, columns| remove_columns table, *columns.keys }
    end
  end

  # Empty columns. EncryptUserPii#down then writes the current values to them.
  def down
    COLUMNS.each do |table, columns|
      columns.each { |name, type| add_column table, name, type }
      add_index table, :email, unique: true
    end
  end

end
