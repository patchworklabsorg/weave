# frozen_string_literal: true

require "rails_helper"

# What a third-party app can really get from the OAuth endpoints (see
# OauthApplicationTrust).
RSpec.describe "Third-party OAuth app", type: :request do
  let(:member) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:redirect_uri) { "https://kite.example.com/cb" }
  let(:application) do
    Doorkeeper::Application.create!(name: "Kite", redirect_uri:, scopes: "openid profile email", trust_level: "third_party")
  end

  def authorize_with(scope)
    get oauth_authorization_path, params: {
      client_id: application.uid, redirect_uri:, response_type: "code", scope:,
      code_challenge: Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest("v" * 64), padding: false), code_challenge_method: "S256"
    }
  end

  def app_token(scope)
    post oauth_token_path, params: {
      grant_type: "client_credentials", client_id: application.uid, client_secret: application.plaintext_secret, scope:
    }
  end

  it "says on the consent page that a member made the app" do
    sign_in_via_magic_link(member)
    authorize_with("openid profile email")

    expect(response).to have_http_status(:ok)
    expect(Nokogiri::HTML(response.body).at_css("#third-party-notice").text).to include("A Weave member made Kite, not Patchwork Labs")
  end

  it "does not say it for an internal app" do
    application.update!(trust_level: "internal")
    sign_in_via_magic_link(member)
    authorize_with("openid profile email")

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("third-party-notice")
  end

  it "can't ask a member for a scope it does not have" do
    sign_in_via_magic_link(member)
    authorize_with("openid admin")

    expect(response.body).to include("The requested scope is invalid")
    expect(response.body).not_to include("oauth-permissions")
  end

  # A token issued while the app became third-party can miss the revocation.
  it "can't use a token with a scope that a third-party app may not have" do
    token = Doorkeeper::AccessToken.create!(application:, resource_owner_id: member.id, scopes: "openid admin", expires_in: 2.hours)
    read = -> { get oauth_userinfo_path, headers: { "Authorization" => "Bearer #{token.plaintext_token}" } }

    read.call
    expect(response).to have_http_status(:unauthorized)

    application.update!(trust_level: "internal")
    read.call
    expect(response).to have_http_status(:ok)
  end

  it "can't mint an app token with a scope it does not have" do
    [*OauthScope.app_scopes.map { |scope| scope.name.to_s }, "admin"].each do |scope|
      app_token(scope)
      expect(response).to have_http_status(:bad_request), scope
      expect(response.parsed_body["error"]).to eq("invalid_scope")
    end
  end
end
