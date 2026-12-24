# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Session revocation", type: :request do
  # Signing in goes through the real magic-link flow so complete_login
  # establishes a validatable user_sessions record for the cookie.
  let(:user) { create(:user, :verified) }

  it "authenticates a freshly logged-in session" do
    sign_in_via_magic_link(user)

    get profile_path

    expect(response).to have_http_status(:ok)
  end

  it "lists the sessions and marks the current one" do
    sign_in_via_magic_link(user)

    get profile_sessions_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Current")
  end

  it "offers to mark an ended session as not mine, and keeps the time it ended" do
    ended = user.user_sessions.create!(session_token: SecureRandom.hex, device_info: "Firefox 140",
                                       expiration_at: 2.days.ago, created_at: 9.days.ago)
    sign_in_via_magic_link(user)

    get profile_sessions_path
    expect(response.body).to include("Not mine").and include("Mark this Firefox 140 session as not mine")

    expect { delete session_path(ended.public_id) }.not_to(change { ended.reload.expiration_at })
    expect(ended).to have_attributes(revoked_at: be_present, signed_out_at: nil)

    get profile_sessions_path
    expect(response.body).to include("Revoked")
    expect(response.body).not_to include("Not mine")
  end

  it "does not let a member mark another member's session" do
    other = create(:user, :verified).user_sessions.create!(session_token: SecureRandom.hex, expiration_at: 1.day.ago)
    sign_in_via_magic_link(user)

    delete session_path(other.public_id)

    expect(flash[:alert]).to eq("Session not found.")
    expect(other.reload).not_to be_revoked_at
  end

  it "keeps the sessions of a locked account, ended" do
    sign_in_via_magic_link(user)

    expect { user.lock! }.not_to(change { user.user_sessions.count })

    expect(user.user_sessions).to all(be_ended.and(be_revoked_at))
  end

  it "stops authenticating once the user is locked" do
    sign_in_via_magic_link(user)

    user.lock!

    get profile_path
    expect(response).to redirect_to("/login")
  end

  it "stops authenticating once the session is signed out (sign out of all)" do
    sign_in_via_magic_link(user)

    user.user_sessions.update_all(signed_out_at: Time.current)

    get profile_path
    expect(response).to redirect_to("/login")
  end

  it "stops authenticating once the session has expired" do
    sign_in_via_magic_link(user)

    user.user_sessions.update_all(expiration_at: 1.hour.ago)

    get profile_path
    expect(response).to redirect_to("/login")
  end

  it "stops authenticating once the account is no longer active" do
    sign_in_via_magic_link(user)

    user.deactivate!

    get profile_path
    expect(response).to redirect_to("/login")
  end
end
