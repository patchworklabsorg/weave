# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Two-factor sign-in", type: :request do
  let(:user) { create(:user, :verified) }

  def enter(code) = post(login_attempt_path(LoginAttempt.last), params: { otp_code: code })

  it "signs a member without an app in with the email link alone" do
    expect { sign_in_via_magic_link(user) }.to change { user.user_sessions.count }.by(1)

    expect(response).to redirect_to(root_path)
    expect(user.user_sessions.sole.second_factor_at).to be_nil
    expect(LoginAttempt.sole).to be_complete
    expect(LoginAttempt.sole.user_session).to eq(user.user_sessions.sole)
  end

  context "when the member has an app" do
    before { add_authenticator_app(user) }

    it "asks for a code before it makes a session" do
      expect { sign_in_via_magic_link(user) }.not_to(change(User::Session, :count))

      expect(session[:user_id]).to be_nil
      follow_redirect!
      expect(response.body).to include("6-digit code", user.email)
    end

    it "signs in with a code, once" do
      sign_in_via_magic_link(user)
      attempt = LoginAttempt.last
      code = app_code(user)
      enter(code)

      expect(response).to redirect_to(root_path)
      expect(session[:user_id]).to eq(user.id)
      expect(user.user_sessions.sole.second_factor_at).to be_present
      expect(attempt.reload.authentication_factors.keys).to contain_exactly("email", "totp")

      delete logout_path
      sign_in_via_magic_link(user)
      enter(code)
      expect(response).to have_http_status(:unprocessable_content)
      expect(session[:user_id]).to be_nil
    end

    it "makes only one session from an attempt" do
      sign_in_via_magic_link(user)
      attempt = LoginAttempt.last
      attempt.add_factor!(:totp)

      expect(attempt.open_session!(session_token: "a", expiration_at: 1.day.from_now)).to be_present
      expect(LoginAttempt.find(attempt.id).open_session!(session_token: "b", expiration_at: 1.day.from_now)).to be_nil
      expect(user.user_sessions.count).to eq(1)
    end

    it "signs in with a backup code, once, and emails the member" do
      code = User::BackupCode.generate_set!(user, active: true).first
      sign_in_via_magic_link(user)

      expect { enter(code.upcase) }.to have_enqueued_mail(UserMailer, :two_factor_changed).with(user, "backup_code_used")
      expect(session[:user_id]).to eq(user.id)

      delete logout_path
      sign_in_via_magic_link(user)
      enter(code)
      expect(session[:user_id]).to be_nil
    end

    it "stops looking at codes after five wrong ones, also in a new attempt" do
      sign_in_via_magic_link(user)
      5.times { enter("000000") }
      sign_in_via_magic_link(user)
      enter(app_code(user))

      expect(response.body).to include("Too many wrong codes")
      expect(session[:user_id]).to be_nil

      travel 16.minutes
      sign_in_via_magic_link(user)
      enter(app_code(user))
      expect(session[:user_id]).to eq(user.id)
    end

    it "throttles the posts of one attempt" do
      freeze_time # the limit counts in fixed minutes
      sign_in_via_magic_link(user)
      11.times { enter("000000") }

      expect(response).to have_http_status(:too_many_requests)
    end

    it "refuses the attempt in another browser" do
      sign_in_via_magic_link(user)
      cookies.delete("login_attempt")
      enter(app_code(user))

      expect(response).to redirect_to(login_path)
      expect(session[:user_id]).to be_nil
    end

    it "refuses an attempt older than 15 minutes" do
      sign_in_via_magic_link(user)
      travel 16.minutes
      enter(app_code(user))

      expect(response).to redirect_to(login_path)
    end

    it "refuses an account that was locked between the steps" do
      sign_in_via_magic_link(user)
      user.update_column(:locked_at, Time.current) # rubocop:disable Rails/SkipsModelValidations
      enter(app_code(user))

      expect(response).to redirect_to(login_path)
      expect(session[:user_id]).to be_nil
      expect(User::Session.count).to eq(0)
    end

    it "asks an admin for a code after the password" do
      user.update!(role: :admin)
      post login_path(format: :json), params: { user: { email: user.email, password: "SecurePassword123!" } }

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to include("error" => "second_factor_required", "redirect_to" => login_attempt_path(LoginAttempt.last))
      expect(User::Session.count).to eq(0)
    end

    it "signs in with a passkey alone" do
      client = fake_passkey_client
      register_passkey(user, client:)
      post passkey_sign_in_options_path, as: :json
      post passkey_sign_in_path, params: { credential: passkey_assertion(client, response.parsed_body.fetch("challenge"), user:) }

      expect(session[:user_id]).to eq(user.id)
      expect(user.user_sessions.sole.second_factor_at).to be_present
    end

    it "continues a pending OAuth authorization after the code, and lets the form reach the client" do
      application = Doorkeeper::Application.create!(name: "Client", redirect_uri: "https://client.example.com/callback", scopes: "profile")
      get oauth_authorization_path, params: { client_id: application.uid, redirect_uri: application.redirect_uri, response_type: "code", scope: "profile" }
      return_to = session[:oauth_return_to]
      sign_in_via_magic_link(user)
      follow_redirect!
      expect(response.headers["Content-Security-Policy"]).to include("form-action 'self' https://client.example.com")

      enter(app_code(user))
      expect(response).to redirect_to(return_to)
    end

    it "lets the form reach the client when the link opens in another browser" do
      application = Doorkeeper::Application.create!(name: "Client", redirect_uri: "https://client.example.com/callback", scopes: "profile")
      return_to = "/oauth/authorize?client_id=#{application.uid}"
      post confirm_magic_link_path(token: User::MagicLink.issue!(user, return_to:).token)
      follow_redirect!
      expect(response.headers["Content-Security-Policy"]).to include("form-action 'self' https://client.example.com")

      enter(app_code(user))
      expect(response).to redirect_to(return_to)
    end

    it "answers a wrong code in JSON" do
      sign_in_via_magic_link(user)
      post login_attempt_path(LoginAttempt.last, format: :json), params: { otp_code: "000000" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["error"]).to include("That code isn't right")
    end
  end

  it "ends a one-factor session when the account gets an app some other way" do
    sign_in_via_magic_link(user)
    add_authenticator_app(user)
    get profile_path

    expect(response).to redirect_to(login_path)
  end
end
