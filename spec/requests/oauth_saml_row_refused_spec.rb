# frozen_string_literal: true

require "rails_helper"

# A SAML app is an oauth_applications row, but no OAuth endpoint works for it,
# not even with its real client secret (see OauthApplicationSaml).
RSpec.describe "OAuth endpoints refuse a SAML app", type: :request do
  let(:application) { create(:saml_service_provider).application }
  let(:credentials) do
    # Kept from the unsaved plaintext: Weave stores only a hash.
    application.renew_secret
    application.save!
    { client_id: application.uid, client_secret: application.plaintext_secret }
  end

  it "refuses the authorize endpoint" do
    sign_in_via_magic_link(create(:user, :verified, :accepted_code_of_conduct))

    get oauth_authorization_path, params: { client_id: application.uid, response_type: "code", scope: "profile",
                                            redirect_uri: "https://sp.example.com/acs", code_challenge: "a" * 43,
                                            code_challenge_method: "S256"
}

    expect(response).not_to be_redirect
    expect(response.body).to include("not authorized to perform this request")
    expect(Doorkeeper::AccessGrant.count).to eq(0)
  end

  it "refuses every grant at the token endpoint" do
    post oauth_token_path, params: { grant_type: "client_credentials", **credentials }
    expect(response.parsed_body["error"]).to eq("unauthorized_client")

    post oauth_token_path, params: { grant_type: "authorization_code", code: "x", redirect_uri: "https://sp.example.com/acs", **credentials }
    expect(response.parsed_body["error"]).to eq("invalid_grant")

    post oauth_token_path, params: { grant_type: "refresh_token", refresh_token: "x", **credentials }
    expect(response.parsed_body["error"]).to eq("invalid_grant")

    expect(Doorkeeper::AccessToken.count).to eq(0)
  end

  it "refuses introspection and revocation" do
    [oauth_introspect_path, oauth_revoke_path].each do |path|
      post path, params: { token: "x", **credentials }

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["error"]).to eq("unauthorized_client")
    end
  end
end
