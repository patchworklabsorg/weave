# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: saml_service_providers
# Database name: primary
#
#  id                   :bigint           not null, primary key
#  acs_url              :string           not null
#  attribute_keys       :string           default([]), not null, is an Array
#  enabled              :boolean          default(TRUE), not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  entity_id            :string           not null
#  oauth_application_id :bigint           not null
#
# Indexes
#
#  index_saml_service_providers_on_entity_id             (entity_id) UNIQUE
#  index_saml_service_providers_on_oauth_application_id  (oauth_application_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (oauth_application_id => oauth_applications.id) ON DELETE => cascade
#
RSpec.describe SamlServiceProvider, type: :model do
  let(:service_provider) { create(:saml_service_provider) }
  let(:application) { service_provider.application }

  it "marks its application as a SAML app with no redirect URI and no scopes" do
    expect(application.reload).to be_saml
    expect(application).to have_attributes(redirect_uri: nil)
    expect(application.scopes.to_a).to be_empty
  end

  it "needs an entity ID that no other app has" do
    expect(build(:saml_service_provider, entity_id: " ")).not_to be_valid
    expect(build(:saml_service_provider, entity_id: service_provider.entity_id)).not_to be_valid
  end

  ["http://sp.example.com/acs", "javascript:alert(1)", "https://", "https://user:pw@sp.example.com/acs",
   "https://sp.example.com/acs#x", "not a url", ""].each do |url|
    it "refuses the ACS URL #{url.inspect}" do
      expect(build(:saml_service_provider, acs_url: url)).not_to be_valid
    end
  end

  it "accepts only attributes that Weave can send" do
    service_provider.attribute_keys = ["", "email", "email"]
    expect(service_provider).to be_valid
    expect(service_provider.attribute_keys).to eq(["email"])

    service_provider.attribute_keys = ["birthday"]
    expect(service_provider).not_to be_valid
  end

  it "keeps a version of each change" do
    expect { service_provider.update!(acs_url: "https://new.example.com/acs") }.to change { service_provider.versions.count }.by(1)
  end

  it "goes away with its application" do
    application.destroy!
    expect(described_class.exists?(service_provider.id)).to be(false)
  end

  describe "the application row" do
    it "takes no redirect URI and no scopes" do
      application.assign_attributes(redirect_uri: "https://sp.example.com/cb", scopes: "profile")

      expect(application).not_to be_valid
      expect(application.errors.attribute_names).to include(:redirect_uri, :scopes)
    end

    it "still needs a redirect URI when it is an OAuth app" do
      expect(Doorkeeper::Application.new(name: "Krater")).not_to be_valid
    end
  end
end
