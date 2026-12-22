# frozen_string_literal: true

require "rails_helper"

# A superadmin moves an app between internal and third-party (see
# OauthApplicationTrust).
RSpec.describe "Admin OAuth application trust level", type: :request do
  let(:application) do
    Doorkeeper::Application.create!(name: "Kite", redirect_uri: "https://kite.example.com/cb", scopes: "openid profile")
  end
  let(:member) { create(:user, :verified) }
  let!(:token) do
    Doorkeeper::AccessToken.create!(application:, resource_owner_id: member.id, scopes: "profile", expires_in: 2.hours, use_refresh_token: true)
  end

  def change_to(level) = patch(trust_level_admin_oauth_application_path(application), params: { trust_level: level })

  it "lets a superadmin limit an app, which revokes its tokens" do
    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    change_to("third_party")

    expect(application.reload).to be_third_party
    expect(token.reload).to be_revoked

    get admin_oauth_application_path(application)
    expect(response.body).to include("Third-party", "Make internal")
  end

  it "tells the superadmin that a member still has the secret of the app" do
    application.update!(trust_level: "third_party", owner: member)
    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    change_to("internal")

    expect(flash[:notice]).to include("Its developers still have the client secret")
  end

  it "logs a regenerated secret for the developers of the app", :versioning do
    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    patch regenerate_secret_admin_oauth_application_path(application)

    expect(DeveloperAppActivity.new(application.reload).entries.first).to have_attributes(actor: "A Weave admin", text: "regenerated the client secret")
  end

  it "keeps an app with a refused scope internal, with its tokens" do
    application.update!(scopes: "profile admin")
    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    change_to("third_party")

    expect(flash[:alert]).to include("can't include admin")
    expect(application.reload).not_to be_third_party
    expect(token.reload).not_to be_revoked
  end

  it "keeps the tokens when an app becomes internal" do
    application.update!(trust_level: "third_party")
    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    change_to("internal")

    expect(application.reload).not_to be_third_party
    expect(token.reload).not_to be_revoked
  end

  it "refuses a plain admin, who also can't give a third-party app a refused scope" do
    application.update!(trust_level: "third_party")
    sign_in_via_magic_link(create(:user, :admin, :verified))
    change_to("internal")
    expect(application.reload).to be_third_party

    patch admin_oauth_application_path(application), params: { doorkeeper_application: { scopes: "profile admin" } }
    expect(response).to have_http_status(:unprocessable_content)
    expect(application.reload.scopes.to_a).to eq(%w[openid profile])

    # trust_level is not a form field.
    patch admin_oauth_application_path(application), params: { doorkeeper_application: { scopes: "profile", trust_level: "internal" } }
    expect(application.reload).to be_third_party
  end
end
