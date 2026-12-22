# frozen_string_literal: true

require "rails_helper"

# The digital ID path in the browser: the member's pages, the identity team's
# pages and the provider's webhook (see DigitalIdProvider).
RSpec.describe "Digital ID verification", type: :request do
  include ActiveJob::TestHelper

  let(:member) { create(:user, :verified, legal_first_name: "Erika", legal_last_name: "Mustermann", birthday: Date.new(1990, 8, 12)) }
  let(:verifier) { create(:user, :identity_team) }
  let(:params) { { verification_method: "digital_id_call", data_notice_read: "1" } }

  before do
    active_key_set_without_holders
    allow(DigitalIdUsage).to receive(:no_call_for?).and_return(false)
  end

  def start_check
    post verification_path, params: params
    member.reload.latest_verification
  end

  describe "the member's page" do
    it "does not offer the path without a provider or without the flag" do
      sign_in_via_magic_link(member)

      get verification_path
      expect(response.body).not_to include(I18n.t("verification.digital_id.intro", provider: "Fake ID"))

      use_fake_digital_id_provider
      Flipper.enable_actor(DigitalIdProvider::OFF_FLAG, member)
      get verification_path
      expect(response.body).not_to include(I18n.t("verification.digital_id.intro", provider: "Fake ID"))
    end

    it "offers the path to a member, and lets the form go to the provider" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)

      get verification_path

      expect(response.body).to include(I18n.t("verification.digital_id.intro", provider: "Fake ID"),
                                       I18n.t("verification.digital_id.submit", provider: "Fake ID"))
      expect(response.headers["Content-Security-Policy"]).to match(/form-action 'self' https:\/\/id\.example/)
    end

    it "hides the upload form while the path is open, and shows it when the path is closed" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)

      get verification_path
      expect(response.body).not_to include(I18n.t("verification.page.submit"))
      expect(response.body.scan("btn-primary").size).to eq(1)

      Flipper.enable_actor(DigitalIdProvider::OFF_FLAG, member)
      get verification_path
      expect(response.body).to include(I18n.t("verification.page.submit"))
    end

    it "refuses an upload while the path is open" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      upload = { verification_method: "document_call", document_type: "passport", data_notice_read: "1",
                 id_document: fixture_file_upload(Rails.root.join("spec/fixtures/files/id_document.png"), "image/png")
}

      expect { post verification_path, params: upload }.not_to change(Verification, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("verification.errors.use_digital_id", provider: "Fake ID"))
    end

    it "shows the upload form when the monthly credit limit closes the path" do
      use_fake_digital_id_provider
      allow(DigitalIdUsage).to receive(:blocked?).and_return(true)
      sign_in_via_magic_link(member)

      get verification_path

      expect(response.body).to include(I18n.t("verification.page.submit"))
      expect(response.body).not_to include(I18n.t("verification.digital_id.submit", provider: "Fake ID"))
    end

    it "sends a member whose uploaded document came back to the check" do
      use_fake_digital_id_provider
      create(:verification, :awaiting_call, user: member, status: "needs_resubmission", resubmission_note: "Blurred.")
      sign_in_via_magic_link(member)

      get verification_path
      expect(response.body).to include(I18n.t("verification.digital_id.submit", provider: "Fake ID"))
      expect(response.body).not_to include(I18n.t("verification.page.resubmit"))

      expect { post verification_path, params: }.to change(Verification, :count).by(1)
      expect(member.reload.latest_verification.verification_method).to eq("digital_id_call")
    end

    it "shows the refusal to a member with a blocker" do
      use_fake_digital_id_provider
      create(:verification, :pre_review, user: member)
      sign_in_via_magic_link(member)

      post verification_path, params: { verification_method: "document_call", document_type: "passport" }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(I18n.t("verification.errors.use_digital_id", provider: "Fake ID"))
    end

    it "starts an attempt and sends the member to the provider" do
      provider = use_fake_digital_id_provider
      sign_in_via_magic_link(member)

      expect { post verification_path, params: }.to change(Verification, :count).by(1)

      expect(response).to redirect_to("https://id.example/session/open")
      expect(member.reload.latest_verification).to have_attributes(verification_method: "digital_id_call", digital_id_provider: "fake")
      expect(provider.started.last[:return_url]).to eq(return_verification_digital_id_url)
      expect(member.verification_status).to eq("pending")
    end

    it "needs the data notice" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)

      expect { post verification_path, params: params.merge(data_notice_read: "0") }.not_to change(Verification, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "refuses a member with the off flag" do
      use_fake_digital_id_provider
      Flipper.enable_actor(DigitalIdProvider::OFF_FLAG, member)
      sign_in_via_magic_link(member)

      expect { post verification_path, params: }.not_to change(Verification, :count)

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "closes the attempt when the provider can't be reached, so the member is not stuck" do
      provider = use_fake_digital_id_provider
      provider.error = DigitalIdProvider::Error.new("down")
      sign_in_via_magic_link(member)

      post verification_path, params: params

      expect(response).to redirect_to(verification_path)
      expect(member.reload.latest_verification).to be_needs_resubmission
      expect(VerificationFlow.submission_blocker(member)).to be_nil
    end

    it "shows the open check with a way back and a way out" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      start_check

      get verification_path

      expect(response.body).to include(I18n.t("verification.page.submitted_digital_id", provider: "Fake ID"),
                                       I18n.t("verification.digital_id.continue"), I18n.t("verification.digital_id.cancel"))
    end

    it "opens the check again with a new session" do
      provider = use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      first = start_check.digital_id_session_id

      post verification_digital_id_path

      expect(response).to redirect_to("https://id.example/session/open")
      expect(provider.deleted).to eq([first])
    end

    it "stops the check, and the member can start again" do
      use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      verification = start_check

      delete verification_digital_id_path

      expect(response).to redirect_to(verification_path)
      expect(verification.reload).to be_needs_resubmission
      follow_redirect!
      expect(response.body).to include(I18n.t("verification.digital_id.submit", provider: "Fake ID"))
    end

    it "reads the result when the member comes back" do
      provider = use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      verification = start_check
      provider.state = :approved
      provider.reading = digital_id_reading

      get return_verification_digital_id_path, params: { verificationSessionId: "x", status: "Approved" }

      expect(response).to redirect_to(verification_path)
      expect(verification.reload).to be_awaiting_call
    end

    it "does not fail on the way back when the provider does not answer" do
      provider = use_fake_digital_id_provider
      sign_in_via_magic_link(member)
      verification = start_check
      provider.error = DigitalIdProvider::Error.new("down")

      get return_verification_digital_id_path

      expect(response).to redirect_to(verification_path)
      expect(verification.reload).to be_submitted
    end
  end

  describe "the identity team's pages" do
    let(:provider) { use_fake_digital_id_provider }

    def attempt(state)
      verification = VerificationFlow.submit(member, document: nil, document_type: nil, verification_method: "digital_id_call").verification
      VerificationFlow.start_digital_id(verification, return_url: "https://weave.example/back")
      return verification.reload if state == :started

      provider.state = :approved
      provider.reading = digital_id_reading
      VerificationFlow.refresh_digital_id(verification)
      VerificationFlow.schedule_call(verification, by: verifier, at: 1.day.from_now) if state == :scheduled
      verification.reload
    end

    before { provider }

    it "lists an open check apart from the pre-review queue, with no pre-review button" do
      verification = attempt(:started)
      sign_in_via_magic_link(verifier)

      get identity_verifications_path
      expect(response.body).to include("In the digital ID check", verification.public_id)

      get identity_verification_path(verification)
      expect(response.body).to include("There is no image and no pre-review")
      expect(response.body).not_to include("Take for pre-review")
    end

    describe "an attempt that waits, but not for a call" do
      def approved(user: member, **values)
        provider.state = :approved
        provider.reading = digital_id_reading(legal_name: "#{user.legal_first_name} #{user.legal_last_name}", date_of_birth: user.birthday, **values)
        verification = VerificationFlow.submit(user, document: nil, document_type: nil, verification_method: "digital_id_call").verification
        VerificationFlow.start_digital_id(verification, return_url: "https://weave.example")
        VerificationFlow.refresh_digital_id(verification.reload)
        verification.reload
      end

      before do
        allow(DigitalIdUsage).to receive(:no_call_for?).and_call_original
        sign_in_via_magic_link(verifier)
      end

      it "asks for the missing country on the attempt page, with no call form, and verifies the member" do
        verification = approved(place_of_birth: "Berlin")

        get identity_verifications_path
        expect(response.body).to include("One value missing: no call needed")

        get identity_verification_path(verification)
        expect(response.body).to include("One value is missing", "<strong>Berlin</strong>", "Country of birth (two letters)", "Ask for a call instead")
        expect(response.body).not_to include("US state that issued the ID", "Call time (")

        patch give_details_identity_verification_path(verification), params: { country_of_birth: "" }
        expect(flash[:alert]).to eq(I18n.t("verification.team.details_missing"))

        patch give_details_identity_verification_path(verification), params: { country_of_birth: "DE" }
        expect(flash[:notice]).to eq("The member is verified. No call is needed.")
        follow_redirect!
        expect(response.body).to include("none (no call)")
      end

      it "still opens the page when the provider does not answer" do
        verification = approved(place_of_birth: "Berlin")
        provider.error = DigitalIdProvider::Error.new("down")

        get identity_verification_path(verification)
        expect(response.body).to include("Weave could not read the result")

        patch give_details_identity_verification_path(verification), params: { country_of_birth: "DE" }
        expect(flash[:alert]).to include("Try again in a minute")
      end

      it "asks for a call from the page, and then shows the call form" do
        verification = approved(place_of_birth: "Berlin")

        patch request_call_identity_verification_path(verification)
        follow_redirect!

        expect(response.body).to include("This attempt now needs a call.")
        expect(response.body).not_to include("One value is missing")
        expect(verification.reload.digital_id_hold).to eq("requested_call")
        get identity_verifications_path
        expect(response.body).to include("Document OK: agree a call time")
      end

      it "lets a verifier skip the call of an attempt from before the holds" do
        verification = approved(place_of_birth: "Berlin")
        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations
        provider.reading = digital_id_reading(place_of_birth: "Berlin, Germany")

        get identity_verification_path(verification)
        expect(response.body).to include("Skip the call", "Record the agreed call time")

        provider.error = DigitalIdProvider::Error.new("down")
        patch skip_call_identity_verification_path(verification)
        expect(flash[:alert]).to include("Try again in a minute")
        provider.error = nil

        patch skip_call_identity_verification_path(verification)
        expect(flash[:notice]).to eq("The member is verified. No call is needed.")
        expect(verification.reload).to be_verified
      end

      it "waits for the guardian of a member under 18, on the team's page and on the member's page" do
        minor = create(:user, :verified, :minor, legal_first_name: "Ada", legal_last_name: "Hopper")
        create(:guardian_consent, :granted, user: minor)
        verification = approved(user: minor, place_of_birth: nil)

        get identity_verifications_path
        expect(response.body).to include("Waiting for the guardian&#39;s ID check")
        get identity_verification_path(verification)
        expect(response.body).to include("They are verified when the guardian passes their own check")

        verification.update_columns(digital_id_hold: "call") # rubocop:disable Rails/SkipsModelValidations
        get identity_verification_path(verification)
        expect(response.body).to include("Keep the call")
        verification.update_columns(digital_id_hold: "guardian") # rubocop:disable Rails/SkipsModelValidations

        delete logout_path
        sign_in_via_magic_link(minor)
        get verification_path
        expect(response.body).to include("Now your parent or guardian must check their own ID")
      end

      it "is closed to a person outside the identity team" do
        verification = approved(place_of_birth: "Berlin")
        delete logout_path
        sign_in_via_magic_link(create(:user, :verified))

        patch give_details_identity_verification_path(verification), params: { country_of_birth: "DE" }
        patch request_call_identity_verification_path(verification)

        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "details")
      end
    end

    it "asks on the call page only for what the provider could not read" do
      verification = attempt(:scheduled)
      sign_in_via_magic_link(verifier)

      get call_identity_verification_path(verification)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Berlin", "identifiers[country_of_birth]")
      expect(response.body).not_to include("identifiers[document_number]", "C01X00T47", "identifiers[issuing_region]", "age_consistent",
                                           "region_consistent", "us_resident", "second_verifier", "guardian_attended", "details_mismatch")

      provider.reading = digital_id_reading(place_of_birth: "Berlin, Germany")
      get call_identity_verification_path(verification)
      expect(response.body).not_to include("identifiers[")
    end

    it "asks for a second verifier when the Knot found a match" do
      verification = attempt(:scheduled)
      verification.update!(knot_review_reason: "birth_match")
      sign_in_via_magic_link(verifier)

      get call_identity_verification_path(verification)

      expect(response.body).to include("Second verifier (a pass needs one)", "different_person_reason")
    end

    it "offers the details mismatch fail when the account changed after the check" do
      verification = attempt(:scheduled)
      member.update_columns(legal_last_name: "Other") # rubocop:disable Rails/SkipsModelValidations
      sign_in_via_magic_link(verifier)

      patch decide_identity_verification_path(verification), params: { outcome: "verified", identifiers: { country_of_birth: "DE" } }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("Failed: details don")

      patch decide_identity_verification_path(verification), params: { details_mismatch: "1" }
      expect(verification.reload).to be_failed
    end

    it "still opens the call page when the provider does not answer" do
      verification = attempt(:scheduled)
      provider.error = DigitalIdProvider::Error.new("down")
      sign_in_via_magic_link(verifier)

      get call_identity_verification_path(verification)

      expect(response.body).to include("Weave could not read the result from the provider now")
    end

    it "records a pass with the provider's values and the verifier's country of birth" do
      verification = attempt(:scheduled)
      sign_in_via_magic_link(verifier)

      patch decide_identity_verification_path(verification), params: {
        outcome: "verified", reason: "", identifiers: { country_of_birth: "DE" }
      }

      expect(response).to redirect_to(identity_verification_path(verification))
      expect(verification.reload).to be_verified
      expect(member.reload).to be_identity_verified
    end

    it "does not record a pass when the provider does not answer" do
      verification = attempt(:scheduled)
      provider.error = DigitalIdProvider::Error.new("down")
      sign_in_via_magic_link(verifier)

      patch decide_identity_verification_path(verification), params: {
        outcome: "verified", identifiers: { country_of_birth: "DE" }
      }

      expect(response).to redirect_to(call_identity_verification_path(verification))
      expect(verification.reload).to be_call_scheduled
    end
  end

  describe "the Didit webhook" do
    let(:verification) do
      create(:verification, user: member, verification_method: "digital_id_call", document_type: nil, id_document: nil,
                            digital_id_provider: "didit", digital_id_session_id: "1111-aaaa")
    end
    let(:body) { { webhook_type: "status.updated", session_id: "1111-aaaa", status: "Approved" }.to_json }

    before do
      allow(DigitalIdProvider::Didit).to receive(:setting) { |name| { webhook_secret: "whsec" }[name] }
      verification
    end

    def deliver(payload = body, signature: OpenSSL::HMAC.hexdigest("SHA256", "whsec", payload), timestamp: Time.current.to_i)
      post webhooks_didit_path, params: payload,
                                headers: { "Content-Type" => "application/json", "X-Signature" => signature, "X-Timestamp" => timestamp.to_s }
    end

    it "starts the result job for the attempt of the session, with no sign-in" do
      expect { deliver }.to have_enqueued_job(DigitalIdResultJob).with(verification.id).and have_enqueued_job(DigitalIdUsageJob)

      expect(response).to have_http_status(:ok)
    end

    it "refuses a wrong signature and an old delivery" do
      expect { deliver(signature: "0" * 64) }.not_to have_enqueued_job(DigitalIdResultJob)
      expect(response).to have_http_status(:unauthorized)

      expect { deliver(timestamp: 1.hour.ago.to_i) }.not_to have_enqueued_job(DigitalIdResultJob)
      expect(response).to have_http_status(:unauthorized)
    end

    it "answers OK for a session it does not know" do
      payload = { session_id: "other" }.to_json

      expect { deliver(payload) }.not_to have_enqueued_job(DigitalIdResultJob)
      expect(response).to have_http_status(:ok)
    end
  end
end
