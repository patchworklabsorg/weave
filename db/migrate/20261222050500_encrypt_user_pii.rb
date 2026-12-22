# frozen_string_literal: true

# Copies the plain-text personal data of users and email_addresses into the
# Lockbox columns, and moves NOT NULL from the plain-text email to the
# encrypted one. Lockbox and BlindIndex derive their keys from the table name,
# so these local models use the same keys as User and EmailAddress.
#
# All of it is one transaction: a failure leaves the plain-text columns in
# charge, and an old app version can't add a row without ciphertext after it.
# The plain-text columns keep their old values until a later migration drops
# them.
class EncryptUserPii < ActiveRecord::Migration[8.1]
  NORMALIZE_EMAIL = ->(email) { email.strip.downcase }

  class MigrationUser < ActiveRecord::Base
    self.table_name = "users"
    has_encrypted :email, :phone_number, :slack_phone, migrating: true
    has_encrypted :birthday, :slack_birthday, type: :date, migrating: true
    blind_index :email, migrating: true, expression: NORMALIZE_EMAIL
  end

  class MigrationEmailAddress < ActiveRecord::Base
    self.table_name = "email_addresses"
    has_encrypted :email, migrating: true
    blind_index :email, migrating: true, expression: NORMALIZE_EMAIL
  end

  MODELS = [MigrationUser, MigrationEmailAddress].freeze

  def up
    MODELS.each do |model|
      model.reset_column_information
      model.connection.execute("LOCK TABLE #{model.quoted_table_name} IN SHARE ROW EXCLUSIVE MODE")
      # A blind index from before a rollback can belong to another row now.
      model.update_all(email_bidx: nil)
      # restart: the plain text is right until this commits, also when an
      # earlier rollback left ciphertext behind.
      without_timestamps(model) { Lockbox.migrate(model, restart: true) }
    end
    # The tables are small, so the NOT NULL scan is short.
    safety_assured do
      MODELS.map(&:table_name).each do |table|
        change_column_null table, :email_ciphertext, false
        change_column_null table, :email_bidx, false
        change_column_null table, :email, true
      end
    end
  end

  # Writes the current values back to the plain-text columns, for a rollback to
  # an app version that reads them. The old emails go first: they are stale, and
  # a stale one can belong to another user now, which the unique index refuses.
  def down
    MODELS.each do |model|
      model.reset_column_information
      model.update_all(email: nil)
      without_timestamps(model) do
        model.find_each do |record|
          values = model.lockbox_attributes.to_h { |name, options| [name, record.public_send(options[:attribute])] }
          model.where(id: record.id).update_all(values)
        end
      end
    end
    safety_assured do
      MODELS.map(&:table_name).each do |table|
        change_column_null table, :email, false
        change_column_null table, :email_bidx, true
        change_column_null table, :email_ciphertext, true
      end
    end
  end

  private

  def without_timestamps(model)
    previous = model.record_timestamps
    model.record_timestamps = false
    yield
  ensure
    model.record_timestamps = previous
  end

end
