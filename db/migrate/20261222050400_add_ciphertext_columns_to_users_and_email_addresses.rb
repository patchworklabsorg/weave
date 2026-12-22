# frozen_string_literal: true

# Lockbox ciphertext and blind index columns for the personal data on users and
# email_addresses. EncryptUserPii fills them.
class AddCiphertextColumnsToUsersAndEmailAddresses < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  USER_COLUMNS = %i[email_ciphertext phone_number_ciphertext slack_phone_ciphertext birthday_ciphertext
                    slack_birthday_ciphertext].freeze

  def change
    USER_COLUMNS.each { |column| add_column :users, column, :text }
    add_column :users, :email_bidx, :string
    add_column :email_addresses, :email_ciphertext, :text
    add_column :email_addresses, :email_bidx, :string

    add_index :users, :email_bidx, unique: true, algorithm: :concurrently
    add_index :email_addresses, :email_bidx, unique: true, algorithm: :concurrently
  end

end
