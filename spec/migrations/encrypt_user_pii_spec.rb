# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261222050500_encrypt_user_pii")
require Rails.root.join("db/migrate/20261224170100_drop_plaintext_pii_columns")

# The data migration: each plain-text value is copied into its Lockbox column,
# and User and EmailAddress read it with their own keys. A later migration
# drops the plain-text columns, so a rollback goes through both.
RSpec.describe EncryptUserPii do
  delegate :connection, to: :'ActiveRecord::Base'

  let!(:user) { create(:user, :verified) }

  after { [User, EmailAddress].each(&:reset_column_information) }

  def run(migration, direction) = ActiveRecord::Migration.suppress_messages { migration.new.migrate(direction) }

  def migrate(direction)
    steps = [described_class, DropPlaintextPiiColumns]
    steps.reverse! if direction == :down
    steps.each { |migration| run(migration, direction) }
  end

  def plaintext(table, id, *columns)
    connection.select_one("SELECT #{columns.join(', ')} FROM #{table} WHERE id = #{id}")
  end

  # A row as it was before the migration: plain text and no ciphertext.
  def make_legacy_row
    migrate(:down)
    connection.execute(<<~SQL.squish)
      UPDATE users SET email = 'Ada@Patchworklabs.org', phone_number = '+18025550100', slack_phone = NULL,
        birthday = '2001-02-03', slack_birthday = '2001-02-04', email_ciphertext = NULL, email_bidx = NULL,
        phone_number_ciphertext = NULL, birthday_ciphertext = NULL, slack_birthday_ciphertext = NULL
      WHERE id = #{user.id}
    SQL
    connection.execute("UPDATE email_addresses SET email_ciphertext = NULL, email_bidx = NULL WHERE user_id = #{user.id}")
  end

  it "encrypts the plain-text values, so the models read and find them" do
    address = user.primary_email_address
    make_legacy_row

    expect { migrate(:up) }.not_to(change { connection.select_value("SELECT updated_at FROM users WHERE id = #{user.id}") })

    expect(User.find(user.id)).to have_attributes(
      email: "ada@patchworklabs.org", phone_number: "+18025550100", slack_phone: nil,
      birthday: Date.new(2001, 2, 3), slack_birthday: Date.new(2001, 2, 4)
    )
    expect(User.find_for_any_email("ada@patchworklabs.org")).to eq(user)
    expect(EmailAddress.find_by(email: address.email)).to eq(address)
  end

  it "refuses a row without ciphertext after it" do
    make_legacy_row
    migrate(:up)

    expect { connection.execute("UPDATE users SET email_ciphertext = NULL WHERE id = #{user.id}") }
      .to raise_error(ActiveRecord::NotNullViolation)
  end

  it "takes the plain text again after a rollback and an edit by the old app version" do
    user.update!(birthday: Date.new(1999, 9, 9), phone_number: "+18025550100")
    migrate(:down)
    connection.execute("UPDATE users SET email = 'new@patchworklabs.org', birthday = '2000-01-01', phone_number = NULL WHERE id = #{user.id}")
    migrate(:up)

    expect(User.find(user.id)).to have_attributes(email: "new@patchworklabs.org", birthday: Date.new(2000, 1, 1), phone_number: nil)
    expect(User.find_by(email: "new@patchworklabs.org")).to eq(user)
  end

  it "runs again after a rollback when two users swapped emails in between" do
    other = create(:user, :verified)
    emails = [user.email, other.email]
    migrate(:down)
    connection.execute("UPDATE users SET email = 'swap@patchworklabs.org' WHERE id = #{other.id}")
    connection.execute("UPDATE users SET email = '#{emails.last}' WHERE id = #{user.id}")
    connection.execute("UPDATE users SET email = '#{emails.first}' WHERE id = #{other.id}")
    migrate(:up)

    expect([User.find(user.id).email, User.find(other.id).email]).to eq(emails.reverse)
    expect(User.find_by(email: emails.last)).to eq(user)
  end

  it "rolls back when a stale plain-text email belongs to another user now" do
    other = create(:user, :verified)
    run(DropPlaintextPiiColumns, :down)
    connection.execute("UPDATE users SET email = '#{user.email}' WHERE id = #{other.id}")

    run(described_class, :down)

    expect(plaintext("users", user.id, "email")).to eq("email" => user.email)
    expect(plaintext("users", other.id, "email")).to eq("email" => other.email)
  end

  it "writes the current values back to plain text on a rollback" do
    user.update!(birthday: Date.new(1999, 9, 9), phone_number: "+18025550100")

    migrate(:down)

    expect(plaintext("users", user.id, "email", "phone_number", "birthday"))
      .to eq("email" => user.email, "phone_number" => user.phone_number, "birthday" => Date.new(1999, 9, 9))
    expect(plaintext("email_addresses", user.primary_email_address.id, "email")).to eq("email" => user.email)
  end
end
