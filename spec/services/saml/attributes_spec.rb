# frozen_string_literal: true

require "rails_helper"

RSpec.describe Saml::Attributes do
  let(:user) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace", email: "ada@example.com") }
  let(:service_provider) { create(:saml_service_provider, attribute_keys: described_class::ALL.keys) }
  let(:application) { service_provider.application }

  def sent = described_class.for(user, application).to_h { |key, _name, values| [key, values] }

  it "sends only the selected attributes" do
    service_provider.update!(attribute_keys: %w[given_name])

    expect(described_class.for(user, application)).to eq([["given_name", "urn:oid:2.5.4.42", ["Ada"]]])
  end

  it "sends nothing when no attribute is selected" do
    service_provider.update!(attribute_keys: [])

    expect(described_class.for(user, application)).to eq([])
  end

  it "leaves out an attribute without a value" do
    expect(sent.keys).to match_array(%w[email given_name family_name name weave_id])
  end

  it "sends groups, roles and patch roles as lists" do
    group = create(:group, name: "Design", slug: "design")
    create(:group_membership, user:, group:)
    ApplicationAccessGrant.create!(application:, grantee: group)
    role = ApplicationRole.create!(application:, key: "hr:viewer", name: "Viewer")
    ApplicationRoleAssignment.create!(role:, assignee: user)
    patch_role = PatchRole.create!(patch: create(:patch, slug: "ganymede"), key: "quilt:viewer", name: "Viewer")
    PatchRoleAssignment.create!(role: patch_role, assignee: user)

    expect(sent).to include("groups" => ["design"], "roles" => ["hr:viewer"], "patches" => ["ganymede=quilt:viewer"])
  end

  describe "email" do
    it "is left out when the member did not confirm it" do
      user.update!(email_confirmed_at: nil)

      expect(sent).not_to have_key("email")
    end

    it "is the address on the app's email domains" do
      application.update!(email_domains: ["patchworklabs.org"])
      expect(sent).not_to have_key("email")

      create(:email_address, user:, email: "ada@patchworklabs.org", confirmed_at: Time.current)
      expect(sent).to include("email" => ["ada@patchworklabs.org"])
    end
  end
end
