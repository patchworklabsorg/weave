# frozen_string_literal: true

require "rails_helper"

# Weave notes which app a member signed in to, so it can end the app's own
# session later (issue #292).
RSpec.describe "App sign-in records", type: :request do
  let(:user) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:redirect_uri) { "https://client.example.com/callback" }
  let(:code_verifier) { SecureRandom.urlsafe_base64(64) }
  let(:application) do
    Doorkeeper::Application.create!(name: "Client", redirect_uri:, scopes: "openid profile email", confidential: false)
  end
  let(:sign_in) { AppSignIn.find_by(user:, application:) }

  def sign_in_to_app(scope: "openid profile")
    challenge = Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest(code_verifier), padding: false)
    post oauth_authorization_path, params: { client_id: application.uid, redirect_uri:, response_type: "code", scope:,
                                             code_challenge: challenge, code_challenge_method: "S256"
}
    code = Rack::Utils.parse_query(URI.parse(response.location).query).fetch("code")
    post oauth_token_path, params: { grant_type: "authorization_code", code:, redirect_uri:, client_id: application.uid, code_verifier: }
    response.parsed_body
  end

  def refresh(token)
    post oauth_token_path, params: { grant_type: "refresh_token", refresh_token: token, client_id: application.uid }
  end

  before { sign_in_via_magic_link(user) }

  it "records a code exchange, with the sub the app got" do
    sign_in_to_app

    expect(response).to have_http_status(:ok)
    expect(sign_in).to have_attributes(subject: user.p_id, ended_at: nil, email_shared: false)
  end

  it "opens the same row again on a refresh, and keeps the first sign-in time" do
    tokens = sign_in_to_app
    first = sign_in.first_signed_in_at
    sign_in.update!(ended_at: Time.current)

    travel 1.hour do
      refresh(tokens["refresh_token"])
    end

    expect(response).to have_http_status(:ok)
    expect(AppSignIn.count).to eq(1)
    expect(sign_in.reload).to have_attributes(ended_at: nil, first_signed_in_at: first)
    expect(sign_in.last_signed_in_at).to be > first
  end

  it "keeps the sub of the app's session on a refresh after the Weave ID changed" do
    tokens = sign_in_to_app
    old_id = user.p_id
    user.regen_pid

    refresh(tokens["refresh_token"])
    expect(response).to have_http_status(:ok)
    expect(sign_in.subject).to eq(old_id)

    sign_in_to_app
    expect(sign_in.reload.subject).to eq(user.reload.p_id)
    expect(user.p_id).not_to eq(old_id)
  end

  it "remembers that the app got the email address, also after a sign-in without that scope" do
    sign_in_to_app(scope: "openid email")
    sign_in_to_app(scope: "openid")

    expect(sign_in.email_shared).to be(true)
  end

  it "records nothing for a refused token" do
    tokens = sign_in_to_app
    AppSignIn.delete_all
    user.update_columns(locked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

    refresh(tokens["refresh_token"])

    expect(response).not_to have_http_status(:ok)
    expect(AppSignIn.count).to eq(0)
  end

  it "records nothing for a token with no user" do
    confidential = Doorkeeper::Application.create!(name: "Machine", redirect_uri:, scopes: "directory")
    post oauth_token_path, params: { grant_type: "client_credentials", client_id: confidential.uid,
                                     client_secret: confidential.plaintext_secret, scope: "directory"
}

    expect(response).to have_http_status(:ok)
    expect(AppSignIn.count).to eq(0)
  end

  it "still gives the token when the record fails" do
    allow(AppSignIn).to receive(:upsert).and_raise(ActiveRecord::StatementInvalid, "boom")

    expect(sign_in_to_app).to include("access_token")
  end
end
