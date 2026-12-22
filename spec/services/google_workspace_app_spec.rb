# frozen_string_literal: true

require "rails_helper"

RSpec.describe GoogleWorkspaceApp do
  it "never takes over a member's app with the same name" do
    impostor = create(:developer_app, name: described_class::NAME)
    result = described_class.ensure!(redirect_uri: "https://accounts.google.com/samlrp/oidc/acs/test")

    expect(result.application).not_to eq(impostor)
    expect(result.application).to have_attributes(owner: nil, trust_level: "internal")
    expect(impostor.reload.redirect_uri).to eq("https://kite.example.com/cb")
  end
end
