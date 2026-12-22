# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Required two-factor sign-in", type: :request do
  let(:admin) { create(:user, :admin, :verified) }

  def set_up_app(user)
    step_up_session(user, :add_totp)
    post totp_path
    patch totp_path, params: { otp_code: app_code(user) }
  end

  def add_passkey(client = fake_passkey_client)
    step_up_session(admin, :add_passkey)
    post options_passkeys_path, as: :json
    credential = client.create(challenge: response.parsed_body.fetch("challenge"), user_verified: true)
    post passkeys_path, params: { credential: credential.to_json }
  end

  it "is for admins and the roles that act on other people's data" do
    member = create(:user, :verified)
    expect(member).not_to be_two_factor_required
    expect(admin).to be_two_factor_required

    allow(member).to receive(:role_keys).and_return(["staff"])
    expect(member).not_to be_two_factor_required
    allow(member).to receive(:role_keys).and_return(["verifier"])
    expect(member).to be_two_factor_required
    expect(User::TWO_FACTOR_ROLES - RoleRegistry.keys).to be_empty
  end

  it "leaves a member alone" do
    sign_in_via_magic_link(create(:user, :verified), two_factor: false)
    get profile_path

    expect(response).to have_http_status(:ok)
  end

  context "when an admin has nothing set up" do
    before { sign_in_via_magic_link(admin, two_factor: false) }

    it "sends them to the setup from every page and engine" do
      [root_path, profile_path, "/admin", "/admin/users", "/admin/flipper", "/admin/blazer", "/admin/jobs", "/oauth/authorized_applications"].each do |path|
        get path
        expect(response).to redirect_to("/profile/two_factor"), path
      end

      get two_factor_path
      expect(response.body).to include("Your role needs two-factor sign-in")
      get passkeys_path
      expect(response).to have_http_status(:ok)
    end

    it "refuses JSON" do
      get profile_path(format: :json)

      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["redirect_to"]).to eq(two_factor_path)
    end

    it "refuses JSON under /admin" do
      get "/admin/search", params: { q: "a" }, as: :json

      expect(response).to have_http_status(:forbidden)
    end

    it "gives the session a new id, so a copy of the old cookie stops working" do
      copy = cookies["_weave_session"]
      set_up_app(admin)
      expect(admin.user_sessions.count).to eq(1)
      get "/admin"
      expect(response).to have_http_status(:ok)

      cookies["_weave_session"] = copy
      get "/admin"
      expect(response).to redirect_to("/login")
    end

    it "lets them sign out" do
      delete logout_path

      expect(session[:user_id]).to be_nil
    end

    it "lets them confirm with an emailed code, which the setup needs" do
      post totp_path
      follow_redirect!
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Email me a code")

      code = admin.user_sessions.sole.issue_step_up_code!(action: "add_totp")
      post verify_code_step_up_path, params: { action_type: "add_totp", return_to: two_factor_path, otp: code }
      post totp_path
      expect(response).to redirect_to(totp_path)
    end

    it "opens the page they asked for after an app is set up" do
      get "/admin/users"
      set_up_app(admin)
      expect(response.body).to include("Save your backup codes", 'href="/admin/users"')

      get "/admin/users"
      expect(response).to have_http_status(:ok)
    end

    it "counts a passkey as the setup, and shows the first backup codes" do
      add_passkey
      expect(response.body).to include("Save your backup codes")
      expect(admin.backup_codes.active.count).to eq(10)

      get "/admin"
      expect(response).to have_http_status(:ok)
    end

    it "goes back to the page after a passkey when backup codes exist already" do
      User::BackupCode.generate_set!(admin, active: true)
      get "/admin/users"
      add_passkey

      expect(response).to redirect_to("/admin/users")
    end

    it "still shows the setup when the OAuth request is too long to keep" do
      get oauth_authorization_path, params: { client_id: "x", state: "s" * 3000 }

      expect(response).to redirect_to("/profile/two_factor")
    end

    it "holds an OAuth authorization until the setup is done" do
      application = Doorkeeper::Application.create!(name: "Client", redirect_uri: "https://client.example.com/callback", scopes: "profile",
                                                    requires_code_of_conduct: false, requires_guardian_consent: false)
      get oauth_authorization_path, params: { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: "code", scope: "profile" }
      expect(response).to redirect_to("/profile/two_factor")

      set_up_app(admin)
      link = Nokogiri::HTML(response.body).at_css('a[href^="/oauth/authorize?client_id="]')
      # Turbo would keep this page's CSP, which blocks the consent form.
      expect(link["data-turbo"]).to eq("false")
      get link["href"]
      expect(response.headers["Content-Security-Policy"]).to include("form-action 'self' https://client.example.com")
      expect(response.headers["Content-Security-Policy"]).to include("form-action 'self' https://client.example.com")
    end
  end

  context "when an admin has only a passkey" do
    let(:client) { fake_passkey_client }

    before { register_passkey(admin, client:) }

    it "asks for the passkey or a backup code after an email link" do
      code = User::BackupCode.generate_set!(admin, active: true).first
      sign_in_via_magic_link(admin, two_factor: false)
      expect(session[:user_id]).to be_nil
      follow_redirect!
      expect(response.body).to include("Use your passkey")
      expect(response.body).not_to include("6-digit code")

      post login_attempt_path(LoginAttempt.last), params: { otp_code: code }
      expect(session[:user_id]).to eq(admin.id)
      expect(StepUp.methods_for(admin, StepUp.find(:add_passkey))).to eq([:passkey, :code])
    end

    it "does not take a code from an app that was never verified" do
      admin.create_totp!
      sign_in_via_magic_link(admin, two_factor: false)
      post login_attempt_path(LoginAttempt.last), params: { otp_code: app_code(admin) }

      expect(session[:user_id]).to be_nil
    end

    it "offers new backup codes when there are none" do
      sign_in_via_magic_link(admin, two_factor: false)
      follow_redirect!
      post passkey_sign_in_options_path, as: :json
      post passkey_sign_in_path, params: { credential: passkey_assertion(client, response.parsed_body.fetch("challenge"), user: admin) }
      get two_factor_path

      expect(response.body).to include("0 backup codes", "Make new codes")
    end

    it "asks for a backup code when the passkey is compromised" do
      admin.passkeys.update_all(compromised_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
      sign_in_via_magic_link(admin, two_factor: false)
      follow_redirect!

      expect(response.body).to include("Enter a backup code", "<details open")
      expect(response.body).not_to include("Use a passkey")
    end

    it "keeps the last passkey, and makes new backup codes without a code" do
      post passkey_sign_in_options_path, as: :json
      post passkey_sign_in_path, params: { credential: passkey_assertion(client, response.parsed_body.fetch("challenge"), user: admin) }

      step_up_session(admin, :remove_passkey)
      expect { delete passkey_path(admin.passkeys.sole) }.not_to change(User::Passkey, :count)
      post backup_codes_path
      expect(response).to redirect_to(step_up_path(action_type: :new_backup_codes, return_to: two_factor_path))
      step_up_session(admin, :new_backup_codes)
      post backup_codes_path
      expect(admin.backup_codes.pending.count).to eq(10)

      add_authenticator_app(admin)
      step_up_session(admin, :remove_passkey)
      expect { delete passkey_path(admin.passkeys.sole) }.to change(User::Passkey, :count).by(-1)
    end
  end

  it "keeps the app of an admin with no passkey" do
    sign_in_via_magic_link(admin, two_factor: false)
    set_up_app(admin)
    code = User::BackupCode.generate_set!(admin, active: true).first
    delete totp_path, params: { otp_code: code }

    expect(admin).to be_two_factor_on
    expect(admin.backup_codes.active.count).to eq(10)
    expect(flash[:alert]).to include("Add a passkey")

    register_passkey(admin)
    travel 1.minute
    delete totp_path, params: { otp_code: app_code(admin) }
    expect(admin).not_to be_two_factor_on
    expect(admin.backup_codes.active.count).to eq(10)
  end

  it "sends an impersonating admin with one factor to the setup" do
    owner = create(:user, :owner, :verified)
    sign_in_via_magic_link(owner)
    post impersonate_admin_user_path(create(:user, :verified))
    get profile_path
    expect(response).to have_http_status(:ok)

    owner.user_sessions.sole.update!(second_factor_at: nil)
    get profile_path
    expect(response).to redirect_to(two_factor_path)
  end

  it "ends the one-factor session of a member with a passkey who becomes an admin" do
    member = create(:user, :verified)
    register_passkey(member)
    sign_in_via_magic_link(member)
    member.update!(role: :admin)
    get profile_path

    expect(response).to redirect_to(login_path)
  end

  it "resets everything for an operator" do
    sign_in_via_magic_link(admin, two_factor: false)
    add_passkey
    add_authenticator_app(admin)

    expect { TwoFactor.reset!(admin) }.to have_enqueued_mail(UserMailer, :two_factor_changed).with(admin, "reset")
    expect(admin).not_to be_needs_second_factor
    expect(admin.backup_codes.count).to eq(0)
    get profile_path
    expect(response).to redirect_to(login_path)
  end
end
