# frozen_string_literal: true

require "rails_helper"

RSpec.describe OauthScope do
  let(:user) { create(:user, :verified) }
  let(:application) do
    Doorkeeper::Application.create!(name: "App", redirect_uri: "https://app.example.com/cb", scopes: "profile patches")
  end

  def values(name) = described_class.consent([name], user, application).first.values.to_h

  it "registers exactly its scopes with Doorkeeper" do
    expect(Doorkeeper.config.scopes.map(&:to_sym)).to match_array(described_class::ALL.map(&:name))
    expect(Doorkeeper.config.scopes_by_grant_type[:authorization_code]).to match_array(described_class.user_scopes.map(&:name))
  end

  it "gives every user scope something to show, and an icon that exists" do
    described_class.user_scopes.each do |scope|
      expect(scope.fields).not_to be_empty, "#{scope.name} has no fields"
      expect { ApplicationController.helpers.icon(scope.icon) }.not_to raise_error
    end
  end

  it "never defines a claim in two fields" do
    names = described_class.user_scopes.flat_map(&:fields).uniq(&:key).flat_map { |field| field.claims.keys }

    expect(names).to eq(names.uniq)
  end

  # An app gets these, but the consent page does not show them. Add a claim here
  # only when the field's first claim already tells the user the same thing.
  it "shows every claim but the known secondary ones" do
    known = %i[given_name family_name email_verified phone_number_verified]
    secondary = described_class.user_scopes.flat_map(&:fields).uniq(&:key).flat_map { |field| field.claims.keys.drop(1) }

    expect(secondary).to match_array(known)
  end

  it "gives every field of the directory API to exactly one scope" do
    fields = (described_class::ALL - [described_class.fetch(:basic_info)]).flat_map(&:directory_fields)

    expect(fields).to match_array(DirectoryUserSerializer::FIELDS.keys)
  end

  it "gives no directory field for a scope it does not know" do
    expect(described_class.directory_fields(%w[emial profile])).to eq(%i[name])
  end

  it "keeps a composite scope to the scopes it includes, for users only" do
    expect(described_class.fetch(:basic_info).fields.map(&:key))
      .to match_array((described_class.fetch(:profile).fields + described_class.fetch(:email).fields).map(&:key))
    expect(described_class.names_granting(:profile)).to contain_exactly(:profile, :basic_info)
    expect(described_class.app_scopes.flat_map(&:fields)).to be_empty
  end

  describe ".consent" do
    it "reads as words, not as claim values" do
      user.update!(birthday: 15.years.ago.to_date)
      allow(user).to receive_messages(us_resident?: true, us_residency_checked_on: Date.new(2026, 12, 1))

      expect(values(:age)).to eq("Age group" => "13 to 17")
      expect(values(:verification)).to eq("Status" => "Not verified")
      expect(values(:residency)).to eq("Lives in the US" => true, "Checked on" => Date.new(2026, 12, 1))
    end

    it "has a label for every verification status" do
      expect(described_class::VERIFICATION_LABELS.keys).to match_array(User::VERIFICATION_STATUSES)
    end

    it "lists linked accounts and patch roles" do
      user.social_profiles.create!(provider: "github", uid: "583231", username: "octocat")
      allow(PatchRoles).to receive(:for).with(user).and_return("ganymede" => %w[lead quilt:viewer])

      expect(values(:social)).to eq("Accounts" => ["GitHub: octocat (ID 583231)"])
      expect(values(:patches)).to eq("Patches" => ["ganymede: lead, quilt:viewer"])
    end

    it "shows no patch roles to an app that does not list the patches scope" do
      application.update!(scopes: "")
      allow(PatchRoles).to receive(:for).and_return("ganymede" => %w[lead])

      expect(values(:patches)).to eq("Patches" => [])
    end

    it "can show every scope for a new user" do
      all = described_class.consent(described_class.user_scopes.map(&:name), user, application)

      # profile and email are covered by basic_info
      expect(all.map { |consent| consent.scope.name }).to eq(described_class.user_scopes.map(&:name) - %i[profile email])
    end
  end
end
