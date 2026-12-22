# frozen_string_literal: true

require "rails_helper"

# The guardian shows an ID to the digital ID provider from the consent page
# (see GuardianIdCheck). No account: the link token is the proof.
RSpec.describe "Guardian ID check", type: :request do
  include ActiveJob::TestHelper

  let(:member) { create(:user, :verified, :minor, first_name: "Ada") }
  let(:token) { SecureRandom.urlsafe_base64(32) }
  let!(:consent) { create(:guardian_consent, :granted, user: member, raw_token: token) }
  let!(:provider) { use_fake_digital_id_provider }

  it "offers the check on the page of a granted consent, and lets the form go to the provider" do
    get guardian_consent_path(token:)

    expect(response.body).to include("Next step: confirm who you are", "We want a video call instead", "Check my ID with Fake ID", guardian_id_check_path(token:))
  end

  it "does not offer it when the member has no digital ID path" do
    Flipper.enable(DigitalIdProvider::OFF_FLAG)

    get guardian_consent_path(token:)

    expect(response.body).not_to include("Confirm who you are")
  end

  it "sends the guardian to the provider with a return URL that has no token" do
    post guardian_id_check_path(token:)

    expect(response).to redirect_to("https://id.example/session/open")
    expect(response.headers["Content-Security-Policy"]).to include("https://id.example")
    expect(provider.started.last[:return_url]).to eq(guardian_id_check_return_url)
    expect(provider.started.last[:return_url]).not_to include(token)
    expect(consent.reload).to be_id_check_open
  end

  it "reads the result on the way back and shows the pass" do
    post guardian_id_check_path(token:)
    provider.state = :approved
    provider.reading = digital_id_reading(legal_name: "Grace Hopper", date_of_birth: Date.new(1980, 12, 9))

    get guardian_id_check_return_path
    expect(response).to redirect_to(guardian_consent_path(token:))
    follow_redirect!

    expect(response.body).to include("We confirmed who you are. Ada needs no video call.")
    expect(response.body).not_to include("Check my ID")
    expect(consent.reload).to be_id_checked
  end

  it "says why a check did not pass, and offers it again" do
    post guardian_id_check_path(token:)
    provider.state = :approved
    provider.reading = digital_id_reading(legal_name: "Erika Mustermann")
    get guardian_id_check_return_path
    follow_redirect!

    expect(response.body).to include("The name on the ID is not the name you signed with", "Open the check again")
  end

  it "shows a plain page on the way back in a browser without the link" do
    get guardian_id_check_return_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Open the link in our email")
  end

  it "does not fail on the way back when the provider does not answer" do
    post guardian_id_check_path(token:)
    provider.error = DigitalIdProvider::Error.new("down")

    get guardian_id_check_return_path

    expect(response).to redirect_to(guardian_consent_path(token:))
  end

  it "does not start a check for the member's own session, a pending consent or an unknown token" do
    sign_in_via_magic_link(member)
    post guardian_id_check_path(token:)
    expect(response).to redirect_to(guardian_consent_path(token:))

    delete logout_path
    pending_token = SecureRandom.urlsafe_base64(32)
    create(:guardian_consent, user: create(:user, :verified, :minor), raw_token: pending_token)
    post guardian_id_check_path(token: pending_token)
    post guardian_id_check_path(token: "nope")

    expect(provider.started).to be_empty
  end

  describe "the call in place of the check" do
    it "records the choice, shows it, and still offers the check" do
      post guardian_call_path(token:)
      expect(response).to redirect_to(guardian_consent_path(token:))
      follow_redirect!

      expect(consent.reload.call_preferred_at).to be_present
      expect(response.body).to include("You asked for a video call.", "Check my ID with Fake ID")
      expect(response.body).not_to include("We want a video call instead")
    end

    it "is offered when the digital ID path is closed" do
      Flipper.enable(DigitalIdProvider::OFF_FLAG)

      get guardian_consent_path(token:)

      expect(response.body).to include("We want a video call instead")
    end

    it "does nothing for the member's own session, a pending consent or an unknown token" do
      sign_in_via_magic_link(member)
      post guardian_call_path(token:)
      expect(consent.reload.call_preferred_at).to be_nil

      delete logout_path
      pending_token = SecureRandom.urlsafe_base64(32)
      pending = create(:guardian_consent, user: create(:user, :verified, :minor), raw_token: pending_token)
      post guardian_call_path(token: pending_token)
      post guardian_call_path(token: "nope")
      expect(pending.reload.call_preferred_at).to be_nil
    end

    it "says that the check comes after the review of a flagged consent" do
      consent.update!(flags: ["quick_grant"])

      get guardian_consent_path(token:)

      expect(response.body).to include("Our team checks your consent first", "We want a video call instead")
      expect(response.body).not_to include("Check my ID")
    end

    it "says that the tries are used up" do
      consent.update!(digital_id_checks: GuardianIdCheck::MAX_CHECKS)

      get guardian_consent_path(token:)

      expect(response.body).to include("You used all the tries")
      expect(response.body).not_to include("Check my ID", "We want a video call instead")
    end
  end

  it "deletes an open session when the guardian takes the consent back" do
    post guardian_id_check_path(token:)

    expect { delete guardian_consent_path(token:) }.to have_enqueued_job(DeleteGuardianIdSessionJob).with(consent.id)
  end

  describe "the Didit webhook" do
    let(:body) { { webhook_type: "status.updated", session_id: "2222-bbbb", status: "Approved" }.to_json }

    before do
      allow(DigitalIdProvider::Didit).to receive(:setting) { |name| { webhook_secret: "whsec" }[name] }
      consent.update!(digital_id_provider: "didit", digital_id_session_id: "2222-bbbb", digital_id_started_at: Time.current)
    end

    it "starts the result job for the consent of the session" do
      expect do
        post webhooks_didit_path, params: body, headers: {
          "Content-Type" => "application/json", "X-Timestamp" => Time.current.to_i.to_s,
          "X-Signature" => OpenSSL::HMAC.hexdigest("SHA256", "whsec", body)
        }
      end.to have_enqueued_job(GuardianIdResultJob).with(consent.id)

      expect(response).to have_http_status(:ok)
    end
  end
end
