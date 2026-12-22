# frozen_string_literal: true

require "rails_helper"

# OpenID Connect prompt=login and max_age, through the real step-up.
RSpec.describe "OpenID Connect reauthentication", type: :request do
  let(:user) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:application) do
    Doorkeeper::Application.create!(name: "Client", redirect_uri: "https://client.example.com/callback", scopes: "openid profile", confidential: false)
  end

  def authorize(**extra)
    get oauth_authorization_path, params: {
      client_id: application.uid, redirect_uri: application.redirect_uri, response_type: "code", scope: "openid profile",
      code_challenge: Base64.urlsafe_encode64(OpenSSL::Digest::SHA256.digest("v" * 64), padding: false), code_challenge_method: "S256",
      state: "s" * 1_100, **extra
    }
  end

  def step_up_params = Rack::Utils.parse_query(URI.parse(response.location).query)

  def step_up!
    params = step_up_params
    code = user.user_sessions.order(:id).last.issue_step_up_code!(action: "oidc_reauth")
    post verify_code_step_up_path, params: { action_type: params["action_type"], return_to: params["return_to"], otp: code }
  end

  it "asks for a step-up for prompt=login, then continues the request" do
    sign_in_via_magic_link(user)
    authorize(prompt: "login")
    expect(response).to redirect_to(/step_up\?action_type=oidc_reauth/)

    step_up!
    expect(response.location).to include("/oauth/authorize?", "client_id=#{application.uid}")

    follow_redirect!
    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Client")
  end

  it "lets the step-up form redirect on to the client" do
    sign_in_via_magic_link(user)
    authorize(prompt: "login")
    follow_redirect!

    expect(response.headers["Content-Security-Policy"]).to match(/form-action [^;]*https:\/\/client\.example\.com/)
  end

  it "asks for a step-up when the session is older than max_age" do
    travel_to(10.minutes.ago) { sign_in_via_magic_link(user) }

    authorize(max_age: 3600)
    expect(response).to have_http_status(:ok)

    authorize(max_age: 60)
    expect(response).to redirect_to(/step_up/)

    step_up!
    follow_redirect!
    expect(response).to have_http_status(:ok)

    authorize(max_age: 60)
    expect(response).to have_http_status(:ok)
  end

  it "does not count a fresh sign-in on another device" do
    travel_to(10.minutes.ago) { sign_in_via_magic_link(user) }
    create_session = { session_token: SecureRandom.hex, expiration_at: 1.day.from_now }
    user.user_sessions.create!(**create_session)

    authorize(max_age: 60)
    expect(response).to redirect_to(/step_up/)
  end

  it "answers login_required for prompt=none with a stale session" do
    travel_to(10.minutes.ago) { sign_in_via_magic_link(user) }

    authorize(max_age: 60, prompt: "none")
    expect(response.location).to start_with("https://client.example.com/callback").and include("error=login_required")
  end

  it "does not ask twice when the person signs in for the request" do
    authorize(prompt: "login", max_age: 0)
    expect(response).to redirect_to(/oauth\/login/)

    sign_in_via_magic_link(user)
    expect(response.location).to include("/oauth/authorize?")
    follow_redirect!
    expect(response).to have_http_status(:ok)
  end

  it "answers login_required while an admin impersonates the user" do
    sign_in_via_magic_link(create(:user, :owner, :verified))
    post impersonate_admin_user_path(user)

    authorize(prompt: "login")
    expect(response.location).to include("error=login_required")
  end
end
