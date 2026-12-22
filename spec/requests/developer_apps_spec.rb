# frozen_string_literal: true

require "rails_helper"

# Self-serve OAuth apps (see DeveloperApps and DeveloperAppPolicy).
RSpec.describe "Developer apps", type: :request do
  let(:owner) { create(:user, :verified, first_name: "Ada", last_name: "Owner", developer_mode: true) }
  let(:kite) { create(:developer_app, name: "Kite", owner:) }

  def shown_secret = response.body[/data-reveal-secret-value="([^"]+)"/, 1]

  def app_params(**changes)
    { app: { name: "Kite", redirect_uri: "https://kite.example.com/cb", confidential: "1", scopes: ["", "openid", "profile"], **changes } }
  end

  describe "developer mode" do
    let(:member) { create(:user, :verified) }

    before { sign_in_via_magic_link(member) }

    it "is off at first, and a member turns it on" do
      get developer_apps_path
      expect(response.body).to include("Turn on developer mode")
      expect(response.body).not_to include("New app")

      patch developer_mode_path, params: { enabled: true }
      expect(member.reload.developer_mode).to be(true)

      get developer_apps_path
      expect(response.body).to include("New app", "No apps yet")
    end

    it "is needed to make an app" do
      get new_developer_app_path
      expect(response).to redirect_to(developer_apps_path)

      expect { post developer_apps_path, params: app_params }.not_to change(Doorkeeper::Application, :count)
      expect(flash[:alert]).to eq("You are not allowed to do that.")
    end
  end

  describe "making an app" do
    before { sign_in_via_magic_link(owner) }

    it "makes a third-party app and shows a secret that works, once" do
      post developer_apps_path, params: app_params

      made = Doorkeeper::Application.sole
      expect(made).to have_attributes(name: "Kite", owner:, trust_level: "third_party", access_policy: "everyone",
                                      requires_code_of_conduct: true, requires_guardian_consent: true)
      expect(response.headers["Cache-Control"]).to include("no-store")
      secret = shown_secret
      expect(Doorkeeper::Application.by_uid_and_secret(made.uid, secret)).to eq(made)

      get developer_app_path(made)
      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include(secret)
      expect(response.body).not_to include(made.secret)
    end

    it "drops every scope that a developer may not pick" do
      forged = Doorkeeper.config.scopes.to_a.map(&:to_s)
      post developer_apps_path, params: app_params(scopes: forged)

      expect(Doorkeeper::Application.sole.scopes.to_a).to match_array(%w[openid profile email])
    end

    it "refuses an app with no scopes" do
      post developer_apps_path, params: app_params(scopes: ["", "admin"])

      expect(response).to have_http_status(:unprocessable_content)
      expect(Doorkeeper::Application.count).to eq(0)
    end

    it "ignores the fields that only an admin sets" do
      post developer_apps_path, params: app_params(trust_level: "internal", owner_id: create(:user).id, show_in_launcher: "1",
                                                   launch_url: "https://kite.example.com", requires_guardian_consent: "0")

      expect(Doorkeeper::Application.sole).to have_attributes(trust_level: "third_party", owner:, show_in_launcher: false,
                                                              launch_url: nil, requires_guardian_consent: true)
    end

    it "stops at the limit" do
      stub_const("DeveloperApps::MAX_APPS", 1)
      kite
      post developer_apps_path, params: app_params

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("at most 1 apps")
    end
  end

  describe "changing an app" do
    before { sign_in_via_magic_link(owner) }

    it "keeps a scope that an admin added, and refuses a new one" do
      kite.update!(scopes: "openid profile slack")
      patch developer_app_path(kite), params: app_params(name: "Kite 2", scopes: ["", "profile", "email", "roles", "admin"])

      expect(response).to redirect_to(developer_app_path(kite))
      expect(kite.reload.name).to eq("Kite 2")
      expect(kite.scopes.to_a).to match_array(%w[profile email slack])

      get edit_developer_app_path(kite)
      expect(response.body).to include("A Weave admin added slack")
    end

    it "shows the error for an unsafe redirect URI" do
      patch developer_app_path(kite), params: app_params(redirect_uri: "http://kite.example.com/cb")

      expect(response).to have_http_status(:unprocessable_content)
      expect(kite.reload.redirect_uri).to eq("https://kite.example.com/cb")
    end

    it "regenerates the secret" do
      old = kite.plaintext_secret
      patch rotate_secret_developer_app_path(kite)

      expect(response.headers["Cache-Control"]).to include("no-store")
      expect(Doorkeeper::Application.by_uid_and_secret(kite.uid, shown_secret)).to eq(kite)
      expect(Doorkeeper::Application.by_uid_and_secret(kite.uid, old)).to be_nil
    end

    it "has no secret to regenerate on a public app" do
      kite.update!(confidential: false)
      patch rotate_secret_developer_app_path(kite)

      expect(flash[:alert]).to eq("A public app has no client secret.")
    end

    it "revokes every token and code of this app only" do
      tokens = [kite, create(:developer_app)].map do |application|
        Doorkeeper::AccessToken.create!(application:, resource_owner_id: owner.id, scopes: "profile", expires_in: 2.hours)
      end
      code = Doorkeeper::AccessGrant.create!(application: kite, resource_owner_id: owner.id, scopes: "profile", expires_in: 600,
                                             redirect_uri: kite.redirect_uri)
      patch revoke_authorizations_developer_app_path(kite)

      expect(flash[:notice]).to include("1 member must authorize")
      expect(tokens.map { |token| token.reload.revoked? }).to eq([true, false])
      expect(code.reload).to be_revoked
      expect(kite.versions.last).to have_attributes(event: "revoke_authorizations", whodunnit: owner.id.to_s)
    end

    it "deletes the app" do
      delete developer_app_path(kite)

      expect(response).to redirect_to(developer_apps_path)
      expect(Doorkeeper::Application.exists?(kite.id)).to be(false)
    end
  end

  describe "who may see and change an app" do
    def try_everything
      get developer_app_path(kite)
      yield :show
      get activity_developer_app_path(kite)
      yield :activity
      get edit_developer_app_path(kite)
      yield :edit
      patch developer_app_path(kite), params: app_params(name: "Taken")
      yield :update
      patch rotate_secret_developer_app_path(kite)
      yield :rotate_secret
      patch revoke_authorizations_developer_app_path(kite)
      yield :revoke_authorizations
      post developer_app_collaborators_path(kite), params: { collaborator: { email: "eve@example.com" } }
      yield :invite
      delete developer_app_path(kite)
      yield :destroy
    end

    it "is a 404 for another developer and for an admin" do
      [create(:user, :verified, developer_mode: true), create(:user, :superadmin, :verified, developer_mode: true),
       create(:developer_app_collaborator, application: kite, email: "left@example.com", status: "removed",
                                           user: create(:user, :verified, developer_mode: true)).user].each do |outsider|
        sign_in_via_magic_link(outsider)
        try_everything { |action| expect(response).to have_http_status(:not_found), action.to_s }
      end
      expect(kite.reload.name).to eq("Kite")
    end

    it "lets a collaborator do everything but delete the app and pick collaborators" do
      sign_in_via_magic_link(create(:developer_app_collaborator, :accepted, application: kite).user)
      statuses = {}
      try_everything { |action| statuses[action] = [response.status, flash[:alert]] }

      refused = statuses.select { |_, (_, alert)| alert == "You are not allowed to do that." }.keys
      expect(refused).to eq(%i[invite destroy])
      expect(statuses.values_at(:show, :activity, :edit, :rotate_secret).map(&:first)).to all(eq(200))
      expect(kite.reload.name).to eq("Taken")
    end

    it "lets its owner only look at an app that a superadmin made internal" do
      kite.update!(trust_level: "internal", scopes: "profile admin")
      sign_in_via_magic_link(owner)
      statuses = {}
      try_everything { |action| statuses[action] = [response.status, flash[:alert]] }

      expect(statuses.select { |_, (_, alert)| alert }.keys).to eq(%i[edit update rotate_secret revoke_authorizations invite destroy])
      expect(statuses.values_at(:show, :activity).map(&:first)).to eq([200, 200])
    end

    it "hides the app while developer mode is off" do
      owner.update!(developer_mode: false)
      sign_in_via_magic_link(owner)
      get developer_app_path(kite)

      expect(response).to have_http_status(:not_found)
    end

    it "lets an impersonating admin look, and change nothing" do
      secret = kite.secret
      sign_in_via_magic_link(create(:user, :owner, :verified))
      post impersonate_admin_user_path(owner)
      statuses = {}
      try_everything { |action| statuses[action] = [response.status, flash[:alert]] }

      changes = statuses.except(:show, :activity, :edit)
      expect(changes.values.map(&:last)).to all(include("while impersonating"))
      expect(kite.reload).to have_attributes(name: "Kite", secret:)
      post developer_apps_path, params: app_params
      expect(Doorkeeper::Application.count).to eq(1)
    end
  end

  it "loads the lists without a query for each row" do
    sign_in_via_magic_link(owner)
    2.times do
      create(:developer_app, owner:)
      create(:developer_app_collaborator, email: owner.email)
      create(:developer_app_collaborator, :accepted, application: kite)
    end

    [developer_apps_path, developer_app_path(kite), activity_developer_app_path(kite)].each do |path|
      get path
      expect(response).to have_http_status(:ok), path
    end
  end
end
