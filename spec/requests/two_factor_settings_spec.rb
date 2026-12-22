# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Managing two-factor sign-in", type: :request do
  let(:user) { create(:user, :verified) }

  before do
    sign_in_via_magic_link(user)
    step_up_session(user, :add_totp)
  end

  def set_up_app
    post totp_path
    follow_redirect!
    patch totp_path, params: { otp_code: app_code(user) }
  end

  def shown_codes = response.body.scan(/<code class="code-chip">([a-z0-9]{5}-[a-z0-9]{5})</).flatten

  def next_code
    travel 1.minute
    app_code(user)
  end

  it "does not count an app until a code proves it" do
    post totp_path
    follow_redirect!
    expect(response.body).to include("<svg", user.reload.totp.secret)
    expect(user).not_to be_two_factor_on

    patch totp_path, params: { otp_code: "000000" }
    expect(response).to redirect_to(totp_path)
    expect(user).not_to be_two_factor_on
  end

  it "turns on, shows ten working backup codes, emails, and signs the other browsers out" do # rubocop:disable RSpec/MultipleExpectations
    other = user.user_sessions.create!(session_token: "other", expiration_at: 1.day.from_now)

    expect { set_up_app }.to have_enqueued_mail(UserMailer, :two_factor_changed).with(user, "app_added")

    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to include("no-store")
    expect(shown_codes.size).to eq(10)
    expect(user.backup_codes.active.count).to eq(10)
    expect(user).to be_two_factor_on
    expect(other.reload).to be_expired

    get two_factor_path
    expect(response.body).to include("10 backup codes")
  end

  it "refuses a setup older than 15 minutes" do
    post totp_path
    travel 16.minutes
    step_up_session(user, :add_totp)
    patch totp_path, params: { otp_code: app_code(user) }

    expect(response).to redirect_to(two_factor_path)
    expect(user).not_to be_two_factor_on
  end

  it "does not replace a working app" do
    set_up_app

    expect { post totp_path }.not_to(change { user.reload.totp.id })
  end

  it "turns off only with a code" do
    set_up_app
    delete totp_path, params: { otp_code: "000000" }
    expect(user).to be_two_factor_on

    expect { delete totp_path, params: { otp_code: next_code } }
      .to have_enqueued_mail(UserMailer, :two_factor_changed).with(user, "app_removed")
    expect(user).not_to be_two_factor_on
    expect(user.backup_codes.count).to eq(0)
  end

  it "keeps the old backup codes until the member turns the new ones on" do # rubocop:disable RSpec/MultipleExpectations
    set_up_app
    old = shown_codes
    post backup_codes_path, params: { otp_code: "000000" }
    expect(response).to redirect_to(two_factor_path)
    expect(user.backup_codes.count).to eq(10)

    post backup_codes_path, params: { otp_code: next_code }
    new = shown_codes
    expect(new.size).to eq(10)
    expect(TwoFactor.check(user, new.first)).to eq(:invalid)
    expect(TwoFactor.check(user, old.first)).to eq(:backup_code)

    patch backup_codes_path
    expect(TwoFactor.check(user, old.second)).to eq(:invalid)
    expect(TwoFactor.check(user, new.first)).to eq(:backup_code)
    expect(user.backup_codes.count).to eq(10)
  end

  it "waits for the member, and emails them, also when all old codes are used" do
    set_up_app
    user.backup_codes.find_each(&:consume!)
    post backup_codes_path, params: { otp_code: next_code }
    expect(user.backup_codes.active.count).to eq(0)

    expect { patch backup_codes_path }.to have_enqueued_mail(UserMailer, :two_factor_changed).with(user, "backup_codes_replaced")
    expect(user.backup_codes.active.count).to eq(10)
  end

  it "tells a member who submits the setup twice that it is on" do
    set_up_app
    patch totp_path, params: { otp_code: next_code }

    expect(response).to redirect_to(two_factor_path)
    expect(flash[:alert]).to include("already on", "make new ones")
    expect(user.backup_codes.count).to eq(10)
  end

  it "makes no backup codes without an app" do
    post backup_codes_path

    expect(response).to redirect_to(two_factor_path)
    expect(user.backup_codes.count).to eq(0)
  end

  it "refuses every change while an admin impersonates the member" do
    delete logout_path
    sign_in_via_magic_link(create(:user, :owner, :verified))
    post impersonate_admin_user_path(user)
    expect(session[:admin_id]).to be_present

    expect { post totp_path }.not_to change(User::Totp, :count)
    expect(response).to redirect_to(two_factor_path)
    get two_factor_path
    expect(response.body).to include("You can&#39;t change two-factor sign-in while impersonating").or include("You can't change two-factor sign-in while impersonating")
  end

  it "keeps the secret out of the versions and the row readable only as ciphertext" do
    set_up_app
    secret = user.reload.totp.secret

    expect(PaperTrail::Version.where(item_type: "User::Totp").map { |version| version.attributes.to_json }.join).not_to include("secret_ciphertext", secret)
    expect(user.totp.secret_ciphertext).not_to include(secret)
  end
end
