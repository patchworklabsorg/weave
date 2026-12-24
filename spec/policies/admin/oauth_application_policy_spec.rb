# frozen_string_literal: true

require "rails_helper"

RSpec.describe Admin::OauthApplicationPolicy do
  def allowed(user) = described_class.new(user, Doorkeeper::Application.new).allowed_scopes

  let(:server_scopes) { Doorkeeper.config.scopes.to_a.map(&:to_s) }

  it "gives a superadmin every scope" do
    expect(allowed(build(:user, :superadmin))).to match_array(server_scopes)
  end

  it "gives an admin every scope but those for a superadmin" do
    expect(allowed(build(:user, :admin))).to match_array(server_scopes - %w[introspect reports slack_lookup])
  end

  it "gives a member and a visitor no scope" do
    expect(allowed(build(:user))).to be_empty
    expect(allowed(nil)).to be_empty
  end

  it "keeps a console-only scope from everyone" do
    stub_const("OauthAppScopes::CONSOLE_ONLY", %w[stash])
    expect(allowed(build(:user, :superadmin))).not_to include("stash")
  end
end
