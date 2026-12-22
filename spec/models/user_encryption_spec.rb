# frozen_string_literal: true

require "rails_helper"

# Personal data on users and email_addresses is encrypted at rest (issue #95).
RSpec.describe User do
  let(:values) { { phone_number: "+18025550100", slack_phone: "802-555-0199", birthday: Date.new(2001, 2, 3), slack_birthday: Date.new(2001, 2, 4) } }
  let!(:user) { create(:user, :verified, email: "Ada@Patchworklabs.org", **values) }
  let(:secrets) { ["ada@patchworklabs.org", "8025550100", "802-555-0199", "2001-02-03", "2001-02-04"] }

  def stored_rows(table) = ActiveRecord::Base.connection.select_all("SELECT * FROM #{table}").to_a.to_s.downcase

  it "keeps no value in plain text in the users, email_addresses and versions tables" do
    user.update!(phone_number: "+18025550111", birthday: Date.new(2001, 2, 5))
    user.update!(email: "grace@patchworklabs.org")

    stored = stored_rows("users") + stored_rows("email_addresses") + stored_rows("versions")
    [*secrets, "grace@patchworklabs.org", "8025550111", "2001-02-05"].each { |value| expect(stored).not_to include(value) }
    expect(PaperTrail::Version.where(item: user).count).to be > 1
  end

  it "reads the values back" do
    expect(described_class.find(user.id)).to have_attributes(email: "ada@patchworklabs.org", **values)
  end

  it "finds a user by the whole email, in any case" do
    expect(described_class.find_by(email: " ADA@patchworklabs.org ")).to eq(user)
    expect(described_class.find_for_any_email("ADA@patchworklabs.org")).to eq(user)
    expect(EmailAddress.where(email: "ada@patchworklabs.org").pluck(:email)).to eq(["ada@patchworklabs.org"])
  end

  it "refuses a second account with the same email, in the model and in the database" do
    copy = build(:user, email: "ADA@patchworklabs.org")

    expect(copy).not_to be_valid
    expect(copy.errors[:email]).to include("has already been taken")
    expect { copy.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "searches by a part of the name or Weave ID, and by the whole email only" do
    user.update!(first_name: "Ada", last_name: "Lovelace")

    ["lovel", "ada love", user.p_id.last(6), "Ada@patchworklabs.org"].each do |query|
      expect(described_class.search(query)).to include(user), query
    end
    expect(described_class.search("patchworklabs.org")).to be_empty
    expect(described_class.search("%")).to be_empty
  end

  it "does not make a new ciphertext when a save changes nothing" do
    loaded = described_class.find(user.id)

    expect { loaded.save! }.not_to(change { described_class.find(user.id).attributes_before_type_cast.slice("phone_number_ciphertext", "updated_at") })
  end

  it "does not report a change when a form sends the same values" do
    loaded = described_class.find(user.id)
    loaded.assign_attributes(email: " ADA@patchworklabs.org", birthday: "2001-02-03", phone_number: "+18025550100", slack_phone: "802-555-0199")

    expect(loaded).not_to be_changed
    expect { loaded.save! }.not_to change(PaperTrail::Version, :count)
  end

  it "encrypts a value that changed in place or through []=" do
    loaded = described_class.find(user.id)
    loaded.phone_number << "0"
    loaded.slack_phone = +"1"
    loaded.slack_phone << "2"
    loaded[:email] = "other@patchworklabs.org"
    loaded[:birthday] = Date.new(2002, 1, 1)
    loaded.save!(validate: false)

    expect(described_class.find_by(email: "other@patchworklabs.org"))
      .to have_attributes(id: user.id, phone_number: "+180255501000", slack_phone: "12", birthday: Date.new(2002, 1, 1))
  end

  it "replaces a value that can't be read" do
    described_class.where(id: user.id).update_all(phone_number_ciphertext: "broken") # rubocop:disable Rails/SkipsModelValidations
    loaded = described_class.find(user.id)
    loaded.phone_number = "+18025550122"
    loaded.save!

    expect(described_class.find(user.id).phone_number).to eq("+18025550122")
  end

  it "clears a value" do
    described_class.find(user.id).update!(birthday: nil, phone_number: "")

    expect(described_class.find(user.id)).to have_attributes(birthday: nil, phone_number: "")
  end

  it "keeps the values out of inspect, JSON and the filtered params" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    shown = user.inspect + user.to_json + filter.filter(values.stringify_keys).to_s

    secrets.each { |value| expect(shown).not_to include(value) }
  end
end
