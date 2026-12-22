# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Step-up", type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user, :verified) }
  let(:client) { fake_passkey_client }
  let(:user_session) { user.user_sessions.order(:id).last }

  def ask_for_code(action, **params)
    ActionMailer::Base.deliveries.clear
    perform_enqueued_jobs { post email_code_step_up_path, params: { action_type: action, **params } }
    ActionMailer::Base.deliveries.last&.text_part&.body.to_s[/^\d{4} \d{4}$/]
  end

  def confirm_with_code(action, code, **params)
    post verify_code_step_up_path, params: { action_type: action, otp: code, **params }
  end

  def confirm_with_passkey(action, by: client, owner: user, **params)
    post passkey_options_step_up_path(action_type: action), as: :json
    credential = passkey_assertion(by, response.parsed_body.fetch("challenge"), user: owner)
    post passkey_step_up_path, params: { action_type: action, credential: credential, **params }
  end

  before { sign_in_via_magic_link(user) }

  describe "removing a passkey" do
    let!(:passkey) { register_passkey(user, client: client) }

    it "asks for a step-up, and removes the passkey after it" do
      expect { delete passkey_path(passkey) }.not_to(change(User::Passkey, :count))
      expect(response).to redirect_to(step_up_path(action_type: :remove_passkey, return_to: passkeys_path))

      confirm_with_passkey(:remove_passkey, return_to: passkeys_path)
      expect(response).to redirect_to(passkeys_path)

      expect { delete passkey_path(passkey) }.to change(User::Passkey, :count).by(-1)
    end

    it "is good for one removal" do
      second = register_passkey(user)
      confirm_with_passkey(:remove_passkey)
      delete passkey_path(second)

      expect { delete passkey_path(passkey) }.not_to(change(User::Passkey, :count))
      expect(response).to redirect_to(/step_up/)
    end

    it "does not offer or accept an emailed code" do
      get step_up_path(action_type: :remove_passkey)
      expect(response.body).to include("Use a passkey")
      expect(response.body).not_to include("Email me a code")

      expect(ask_for_code(:remove_passkey)).to be_nil

      code = user_session.issue_step_up_code!(action: "remove_passkey")
      confirm_with_code(:remove_passkey, code)
      expect(user_session.reload.last_step_up_at).to be_nil
    end

    it "does not take a code for an action that allows email" do
      code = ask_for_code(:oidc_reauth)
      confirm_with_code(:oidc_reauth, code)
      delete passkey_path(passkey)

      expect(response).to redirect_to(/step_up/)
      expect(user.passkeys.count).to eq(1)
    end

    it "takes an emailed code when the only passkey is turned off" do
      passkey.update!(compromised_at: Time.current)
      confirm_with_code(:remove_passkey, ask_for_code(:remove_passkey))

      expect { delete passkey_path(passkey) }.to change(User::Passkey, :count).by(-1)
    end
  end

  describe "adding a passkey" do
    it "needs an emailed code for the first one" do
      post options_passkeys_path, as: :json
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["redirect_to"]).to start_with("/step_up")

      confirm_with_code(:add_passkey, ask_for_code(:add_passkey))
      post options_passkeys_path, as: :json
      expect(response).to have_http_status(:ok)
    end

    it "refuses to store a passkey without the step-up" do
      expect { post passkeys_path, params: { credential: "{}" } }.not_to(change(User::Passkey, :count))
      expect(response).to redirect_to(/step_up/)
    end

    # Otherwise the email could add a passkey, and that passkey remove the
    # member's own.
    it "needs a passkey when the account has one" do
      register_passkey(user, client: client)

      expect(ask_for_code(:add_passkey)).to be_nil
      confirm_with_passkey(:add_passkey)
      expect(user_session.reload).to be_recently_stepped_up(for_action: :add_passkey)
    end
  end

  describe "changing email addresses" do
    let!(:address) { create(:email_address, :confirmed, user: user) }

    it "asks for a step-up before each change" do
      original = user.email
      post email_addresses_path, params: { email_address: { email: "new@example.com" } }
      patch make_primary_email_address_path(address)
      delete email_address_path(address)

      expect(response).to redirect_to(step_up_path(action_type: :email_change, return_to: edit_profile_path))
      expect(user.reload.email).to eq(original)
      expect(user.email_addresses.count).to eq(2)
    end

    it "starts one primary change after the step-up" do
      confirm_with_code(:email_change, ask_for_code(:email_change))
      patch make_primary_email_address_path(address)

      expect(user.email_change_requests.sole.new_email).to eq(address.email)
      expect(user_session.reload).not_to be_recently_stepped_up(for_action: :email_change)
      expect(user_session.authenticated_at).to eq(user_session.last_step_up_at)
    end

    it "cannot be bypassed through the profile form" do
      expect { patch update_profile_path, params: { user: { first_name: "Ada", email: "new@example.com" } } }
        .not_to(change { user.reload.email })
      expect(user.first_name).to eq("Ada")
    end

    it "cannot be bypassed by an admin in the admin panel" do
      admin = create(:user, :owner, :verified)
      delete logout_path
      sign_in_via_magic_link(admin)

      expect { patch admin_user_path(admin), params: { reason: "Typo", user: { first_name: "Ada", email: "new@example.com" } } }
        .not_to(change { admin.reload.email })
      expect(admin.first_name).to eq("Ada")
    end

    it "does not let an admin set a password through the profile form" do
      admin = create(:user, :admin, :verified)
      delete logout_path
      sign_in_via_magic_link(admin)

      expect { patch update_profile_path, params: { user: { password: "Taken-over-1!", password_confirmation: "Taken-over-1!" } } }
        .not_to(change { admin.reload.password_digest })
    end
  end

  describe "with two-factor sign-in" do
    before do
      add_authenticator_app(user)
      user_session.update!(second_factor_at: Time.current)
    end

    def confirm_with_app(action, code) = post(two_factor_step_up_path, params: { action_type: action, otp_code: code })

    it "takes a code from the app, and shows no email option" do
      get step_up_path(action_type: :add_passkey)
      expect(response.body).to include("Confirm with a code")
      expect(response.body).not_to include("Email me a code")

      confirm_with_app(:add_passkey, "000000")
      expect(user_session.reload).not_to be_recently_stepped_up(for_action: :add_passkey)

      confirm_with_app(:add_passkey, app_code(user))
      expect(response).to redirect_to(passkeys_path)
      expect(user_session.reload).to be_recently_stepped_up(for_action: :add_passkey)
    end

    it "removes a lost passkey with a backup code, which works once" do
      passkey = register_passkey(user, client: client)
      code = User::BackupCode.generate_set!(user, active: true).first
      confirm_with_app(:remove_passkey, code)
      expect { delete passkey_path(passkey) }.to change(User::Passkey, :count).by(-1)

      confirm_with_app(:remove_passkey, code)
      expect(user_session.reload).not_to be_recently_stepped_up(for_action: :remove_passkey)
    end

    it "stops after five wrong codes" do
      5.times { confirm_with_app(:add_passkey, "000000") }
      confirm_with_app(:add_passkey, app_code(user))
      expect(flash[:alert]).to include("Too many wrong codes")
    end

    it "refuses an emailed code, also for an OAuth client" do
      %i[remove_passkey oidc_reauth].each { |action| expect(ask_for_code(action)).to be_nil }
    end
  end

  describe "setting up an authenticator app" do
    # Else a stolen session could add an app, and remove the passkey with it.
    it "needs the passkey when the account has one" do
      register_passkey(user, client: client)

      expect { post totp_path }.not_to change(User::Totp, :count)
      expect(response).to redirect_to(step_up_path(action_type: :add_totp, return_to: two_factor_path))
      expect(ask_for_code(:add_totp)).to be_nil

      confirm_with_passkey(:add_totp)
      expect(response).to redirect_to(two_factor_path)
      expect { post totp_path }.to change(User::Totp, :count).by(1)
    end

    it "does not show or finish another session's setup" do
      TwoFactor.start_setup!(user)

      get totp_path
      expect(response).to redirect_to(/step_up/)
      patch totp_path, params: { otp_code: app_code(user) }
      expect(user.reload).not_to be_two_factor_on
    end

    it "does not take a code when two-factor sign-in is off" do
      post two_factor_step_up_path, params: { action_type: :add_totp, otp_code: "000000" }
      expect(flash[:alert]).to include("not on")
    end
  end

  describe "the emailed code" do
    it "works once" do
      code = ask_for_code(:oidc_reauth)
      confirm_with_code(:oidc_reauth, code)
      user_session.reload.clear_step_up!

      confirm_with_code(:oidc_reauth, code)
      expect(user_session.reload).not_to be_recently_stepped_up(for_action: :oidc_reauth)
    end

    it "works only for the action it was asked for" do
      code = ask_for_code(:oidc_reauth)
      confirm_with_code(:email_change, code)

      expect(user_session.reload.last_step_up_at).to be_nil
    end

    it "expires" do
      code = ask_for_code(:oidc_reauth)

      travel(11.minutes) { confirm_with_code(:oidc_reauth, code) }
      expect(user_session.reload.last_step_up_at).to be_nil
    end

    it "stops after five wrong tries" do
      code = ask_for_code(:oidc_reauth)
      5.times { confirm_with_code(:oidc_reauth, "nope") }

      confirm_with_code(:oidc_reauth, code)
      expect(user_session.reload.last_step_up_at).to be_nil
    end

    it "is sent at most once a minute" do
      expect(ask_for_code(:oidc_reauth)).to be_present
      expect(ask_for_code(:oidc_reauth)).to be_nil

      travel(61.seconds) { expect(ask_for_code(:oidc_reauth)).to be_present }
    end

    it "does not work in another session" do
      code = ask_for_code(:oidc_reauth)
      other = create(:user, :verified)
      reset!
      sign_in_via_magic_link(other)

      confirm_with_code(:oidc_reauth, code)
      expect(other.user_sessions.sole.last_step_up_at).to be_nil
    end

    it "is encrypted in the queue" do
      post email_code_step_up_path, params: { action_type: :oidc_reauth }

      expect(enqueued_jobs.last["arguments"].to_json).not_to match(/\b\d{8}\b/)
    end
  end

  describe "the passkey" do
    before { register_passkey(user, client: client) }

    it "must belong to the member" do
      other = create(:user, :verified)
      other_client = fake_passkey_client
      register_passkey(other, client: other_client)

      confirm_with_passkey(:oidc_reauth, by: other_client, owner: other)

      expect(flash[:alert]).to match(/isn't set up for your account/)
      expect(user_session.reload.last_step_up_at).to be_nil
    end

    it "must sign a step-up challenge, not a sign-in one" do
      post passkey_sign_in_options_path, as: :json
      credential = passkey_assertion(client, response.parsed_body.fetch("challenge"), user: user)
      post passkey_step_up_path, params: { action_type: :oidc_reauth, credential: credential }

      expect(user_session.reload.last_step_up_at).to be_nil
    end
  end

  it "expires after fifteen minutes" do
    step_up_session(user, :email_change)

    travel(16.minutes) { post email_addresses_path, params: { email_address: { email: "new@example.com" } } }
    expect(response).to redirect_to(/step_up/)
  end

  ["https://evil.example/", "//evil.example", "/\\evil.example", "javascript:alert(1)"].each do |return_to|
    it "does not go back to #{return_to}" do
      confirm_with_code(:email_change, ask_for_code(:email_change), return_to: return_to)

      expect(response).to redirect_to(edit_profile_path)
      expect(user_session.reload.last_step_up_at).to be_present
    end
  end

  it "refuses an unknown action" do
    get step_up_path(action_type: "everything")

    expect(response).to redirect_to(profile_path)
  end

  it "needs a signed-in member" do
    delete logout_path
    get step_up_path(action_type: :email_change)

    expect(response).to redirect_to("/login")
  end

  it "is refused to an admin who impersonates the member" do
    delete logout_path
    admin = create(:user, :owner, :verified)
    sign_in_via_magic_link(admin)
    post impersonate_admin_user_path(user)

    post email_addresses_path, params: { email_address: { email: "new@example.com" } }
    expect(flash[:alert]).to match(/while impersonating/)
    expect(user.email_addresses.count).to eq(1)

    expect(ask_for_code(:email_change)).to be_nil
    expect(admin.user_sessions.sole.step_up_code_digest).to be_nil
  end
end
