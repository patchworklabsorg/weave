# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin session revoker", type: :request do
  let(:application) { Doorkeeper::Application.create!(name: "Wiki", redirect_uri: "https://wiki.example.com/cb") }
  let(:url) { "https://wiki.example.com/revoke" }
  let(:page) { admin_oauth_application_revoker_path(application) }

  before { Flipper.enable(:session_revokers) }

  context "when signed in as a plain admin" do
    before { sign_in_via_magic_link(create(:user, :admin, :verified)) }

    it "shows the settings but changes nothing" do
      revoker = create(:application_revoker, application:)
      secret = revoker.secret

      patch page, params: { revoker: { url: "https://evil.example.com" } }
      post test_admin_oauth_application_revoker_path(application)
      patch rotate_secret_admin_oauth_application_revoker_path(application)
      delete page

      expect(revoker.reload.url).to eq(url)
      expect(RevokerCall.count).to eq(0)
      expect(revoker.secret).to eq(secret)
      get page
      expect(response.body).to include(url)
      expect(response.body).not_to include("Send test")
      expect(response.body).not_to include(revoker.secret)
    end
  end

  context "when signed in as a superadmin" do
    let(:superadmin) { create(:user, :superadmin, :verified) }

    before { sign_in_via_magic_link(superadmin) }

    it "adds a revoker and shows its secret once" do
      patch page, params: { revoker: { adapter: "webhook", url: } }

      secret = application.reload.revoker.secret
      expect(response.body).to include(secret)
      expect(response.headers["Cache-Control"]).to include("no-store")

      get page
      expect(response.body).not_to include(secret)
    end

    it "shows a new secret for a new URL, and none when nothing changed" do
      revoker = create(:application_revoker, application:)
      patch page, params: { revoker: { adapter: "webhook", url: } }
      expect(response).to redirect_to(page)

      patch page, params: { revoker: { url: "https://wiki.example.com/new" } }
      expect(response.body).to include(revoker.reload.secret)
    end

    it "adds a Back-Channel Logout revoker, which has no secret" do
      patch page, params: { revoker: { adapter: "backchannel_logout", url: } }
      expect(response).to redirect_to(page)
      patch rotate_secret_admin_oauth_application_revoker_path(application)

      expect(ApplicationRevoker.sole).to have_attributes(adapter: "backchannel_logout", secret: nil)
      get page
      expect(response.body).not_to include("Signing secret")
    end

    it "keeps the form when the type is missing or unknown" do
      ["", "carrier_pigeon"].each do |adapter|
        patch page, params: { revoker: { adapter:, url: } }

        expect(response).to have_http_status(:unprocessable_content)
      end
      expect(ApplicationRevoker.count).to eq(0)
    end

    it "keeps the form when the URL is wrong" do
      patch page, params: { revoker: { adapter: "webhook", url: "nope" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(ApplicationRevoker.count).to eq(0)
    end

    it "rotates the secret, and removes the revoker" do
      revoker = create(:application_revoker, application:)
      old = revoker.secret
      patch rotate_secret_admin_oauth_application_revoker_path(application)
      expect(revoker.reload.secret).not_to eq(old)
      expect(response.body).to include(revoker.secret)

      delete page
      expect(ApplicationRevoker.count).to eq(0)
    end

    it "queues a test call for the superadmin's own account" do
      create(:application_revoker, application:)

      expect { post test_admin_oauth_application_revoker_path(application) }.to have_enqueued_job(CallRevokerJob)

      expect(RevokerCall.sole).to have_attributes(reason: "test", subject: superadmin.p_id, app_sign_in: nil)
    end

    it "sends no test while the flag is off or without a revoker" do
      post test_admin_oauth_application_revoker_path(application)
      Flipper.disable(:session_revokers)
      create(:application_revoker, application:)
      post test_admin_oauth_application_revoker_path(application)

      expect(RevokerCall.count).to eq(0)
    end

    it "shows the last call on the app page, and the log without an N+1" do
      revoker = create(:application_revoker, application:)
      members = Array.new(2) { create(:app_sign_in, application:) }
      members.each { |sign_in| RevokerCall.start(sign_in, reason: "access_removed") }
      RevokerCall.find_each { |call| call.update!(attempts: 1, last_attempt_at: Time.current, response: { status: 503, body: "down" }) }
      RevokerCall.start_test(revoker, superadmin)

      get page
      members.each { |sign_in| expect(response.body).to include(ERB::Util.html_escape(sign_in.user.full_name)) }

      get admin_oauth_application_path(application)
      expect(response.body).to include("Session revoker", "HTTP 503", url)
    end
  end
end
