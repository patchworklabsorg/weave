# frozen_string_literal: true

require "rails_helper"

# The digital ID path of VerificationFlow (see DigitalIdProvider).
RSpec.describe VerificationFlow do
  include ActiveJob::TestHelper

  # The account matches digital_id_reading (spec/support/digital_id_helpers.rb).
  let(:member) { create(:user, :verified, legal_first_name: "Erika", legal_last_name: "Mustermann", birthday: Date.new(1990, 8, 12)) }
  let(:verifier) { create(:user, :identity_team) }
  let(:return_url) { "https://weave.example/verification/digital_id/return" }
  let!(:provider) { use_fake_digital_id_provider }

  before { active_key_set_without_holders }

  def submit = described_class.submit(member, document: nil, document_type: nil, verification_method: "digital_id_call")

  def started
    verification = submit.verification
    described_class.start_digital_id(verification, return_url:)
    verification.reload
  end

  def approved
    verification = started
    provider.state = :approved
    provider.reading = digital_id_reading
    described_class.refresh_digital_id(verification)
    verification.reload
  end

  def decide(verification, outcome: "verified", **overrides)
    described_class.decide(verification, by: verifier, outcome:, reason: "Face matched the ID held up on the call.",
                                         age_consistent: true, region_consistent: true,
                                         residency: { us_resident: false, us_state: "", evidence_type: "" }, **overrides)
  end

  describe ".submit" do
    it "makes an attempt with no image and no pre-review notice" do
      result = nil
      expect { result = submit }.not_to have_enqueued_job(NotifyIdentityTeamJob)

      expect(result).to be_success
      expect(result.verification).to have_attributes(status: "submitted", verification_method: "digital_id_call", document_type: nil)
      expect(result.verification.id_document).not_to be_attached
    end

    it "refuses a member without the flag" do
      Flipper.disable(DigitalIdProvider::FLAG)

      expect(submit.errors[:verification_method]).to eq(I18n.t("verification.errors.digital_id_unavailable"))
    end

    it "refuses when the free credit is used up and block_at_limit is set" do
      allow(DigitalIdUsage).to receive(:blocked?).and_return(true)

      expect(submit).not_to be_success
    end
  end

  describe ".start_digital_id" do
    it "stores the session id, logs the start and checks the use" do
      verification = submit.verification

      url = nil
      expect { url = described_class.start_digital_id(verification, return_url:) }
        .to have_enqueued_job(DigitalIdUsageJob).and have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_started", verification)

      expect(url).to eq("https://id.example/session/open")
      expect(verification.reload).to have_attributes(digital_id_provider: "fake", digital_id_session_id: start_with("sess-"))
      expect(verification.events.pluck(:kind)).to eq(%w[submitted digital_id_started])
      expect(provider.started.last[:return_url]).to eq(return_url)
    end

    it "deletes the session from before when the member opens the check again" do
      verification = started
      first = verification.digital_id_session_id

      described_class.start_digital_id(verification, return_url:)

      expect(provider.deleted).to eq([first])
      expect(verification.reload.digital_id_session_id).not_to eq(first)
    end

    it "returns nil when the provider can't be reached" do
      verification = submit.verification
      provider.error = DigitalIdProvider::Error.new("down")

      expect(described_class.start_digital_id(verification, return_url:)).to be_nil
      expect(verification.reload.digital_id_session_id).to be_nil
    end

    it "does nothing for a document call" do
      expect(described_class.start_digital_id(create(:verification, user: member), return_url:)).to be_nil
    end
  end

  describe ".refresh_digital_id" do
    it "moves an approved check to awaiting_call with no pre-reviewer, and tells the member and the team" do
      verification = started
      provider.state = :approved
      provider.reading = digital_id_reading

      expect { expect(described_class.refresh_digital_id(verification)).to be(true) }
        .to have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_passed", verification)
        .and have_enqueued_mail(VerificationMailer, :status_changed)

      expect(verification.reload).to have_attributes(status: "awaiting_call", pre_reviewer: nil, document_type: "passport")
      expect(verification.pre_reviewed_at).to be_present
      expect(verification.events.last).to have_attributes(kind: "digital_id_passed", data: { "provider" => "fake", "document_type" => "passport" })
    end

    it "stores no value from the ID" do
      verification = approved

      stored = [verification.attributes, verification.events.map(&:data), PaperTrail::Version.where(item: verification).map(&:attributes)].to_s
      expect(stored).not_to include("C01X00T47", "Berlin", "1990-08-12")
    end

    it "changes nothing while the check is not complete" do
      verification = started

      expect(described_class.refresh_digital_id(verification)).to be(false)
      expect(verification.reload).to be_submitted
    end

    it "closes the attempt when the name or the birthday differs from the account" do
      verification = started
      provider.state = :approved
      provider.reading = digital_id_reading(legal_name: "Max Mustermann")

      expect { described_class.refresh_digital_id(verification) }.to have_enqueued_job(DeleteDigitalIdSessionJob).with(verification.id)

      expect(verification.reload).to have_attributes(status: "needs_resubmission",
                                                     resubmission_note: I18n.t("verification.digital_id.closed.details_mismatch", provider: "Fake ID"))
      expect(member.reload.verification_status).to eq("needs_submission")
    end

    it "closes the attempt when the reading is not complete" do
      verification = started
      provider.state = :approved
      provider.reading = digital_id_reading(document_number: nil)

      described_class.refresh_digital_id(verification)

      expect(verification.reload.resubmission_note).to eq(I18n.t("verification.digital_id.closed.unreadable", provider: "Fake ID"))
    end

    it "closes a declined or expired check, so the member can start again at once" do
      %i[declined expired].each do |state|
        verification = started
        provider.state = state

        expect(described_class.refresh_digital_id(verification)).to be(true)

        expect(verification.reload).to be_needs_resubmission
        expect(verification.events.last).to have_attributes(kind: "digital_id_closed", data: { "reason" => state.to_s })
        expect(described_class.submission_blocker(member)).to be_nil
      end
    end

    it "tells the team one time when the provider asks for a manual review" do
      verification = started
      provider.state = :review

      expect { 2.times { described_class.refresh_digital_id(verification) } }
        .to have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_in_review", verification).once
      expect(verification.reload).to be_submitted
    end

    it "does nothing after the attempt moved" do
      verification = approved

      expect(described_class.refresh_digital_id(verification)).to be(false)
    end
  end

  describe ".close_digital_id" do
    it "lets the member stop the check, with no email" do
      verification = started

      expect { described_class.close_digital_id(verification, reason: :cancelled, actor: member) }.not_to have_enqueued_mail

      expect(verification.reload).to be_needs_resubmission
    end

    it "refuses a document call" do
      expect(described_class.close_digital_id(create(:verification, user: member), reason: :cancelled)).to be(false)
    end
  end

  it "keeps a digital ID attempt out of pre-review" do
    expect(described_class.start_pre_review(started, by: verifier)).to be(false)
  end

  describe ".decide" do
    def scheduled
      verification = approved
      described_class.schedule_call(verification, by: verifier, at: 1.day.from_now)
      verification.reload
    end

    it "passes with the provider's values, gives them to the Knot and deletes the provider's copy" do
      verification = scheduled
      seen = nil
      subscription = ActiveSupport::Notifications.subscribe(VerificationIdentifiers::EVENT) { |event| seen = event.payload[:identifiers] }
      identifiers = described_class.digital_id_identifiers(verification, country_of_birth: "de")

      result = nil
      expect { result = decide(verification, identifiers:) }.to have_enqueued_job(DeleteDigitalIdSessionJob).with(verification.id)

      expect(result).to be_success
      expect(verification.reload).to be_verified
      expect(seen).to have_attributes(document_number: "C01X00T47", legal_name: "Erika Mustermann", country_of_birth: "DE",
                                      national_id_absent: true, country_of_birth_absent: false)
    ensure
      ActiveSupport::Notifications.unsubscribe(subscription)
    end

    it "needs the provider's values for a pass" do
      expect(decide(scheduled, identifiers: nil).errors).to include(identifiers: "are required for a pass")
    end

    it "needs the country of birth when the ID shows a place of birth" do
      verification = scheduled

      result = decide(verification, identifiers: described_class.digital_id_identifiers(verification))

      expect(result.errors.keys).to eq([:identifiers_country_of_birth])
    end

    it "counts no place of birth on the ID as not shown" do
      verification = scheduled
      provider.reading = digital_id_reading(place_of_birth: nil)

      expect(decide(verification, identifiers: described_class.digital_id_identifiers(verification))).to be_success
    end

    it "lets the verifier give the US state that the provider did not find" do
      provider_reading = digital_id_reading(document_type: "driving_licence", issuing_country: "US", place_of_birth: nil)
      verification = scheduled
      provider.reading = provider_reading

      expect(described_class.digital_id_identifiers(verification)).not_to be_valid
      expect(described_class.digital_id_identifiers(verification, issuing_region: "vt")).to be_valid
    end

    it "fails without the provider's values" do
      expect(decide(scheduled, outcome: "failed", identifiers: nil)).to be_success
    end
  end

  describe "DeleteDigitalIdSessionJob" do
    it "deletes the provider's copy of a closed attempt one time" do
      verification = started
      session_id = verification.digital_id_session_id
      described_class.close_digital_id(verification, reason: :cancelled, actor: member)

      2.times { DeleteDigitalIdSessionJob.perform_now(verification.id) }

      expect(provider.deleted).to eq([session_id])
      expect(verification.reload.digital_id_deleted_at).to be_present
      expect(verification.events.last.kind).to eq("digital_id_deleted")
    end

    it "keeps the session of an open attempt" do
      verification = started

      DeleteDigitalIdSessionJob.perform_now(verification.id)

      expect(provider.deleted).to be_empty
    end

    it "is started again by the purge job for a closed attempt that still has a session" do
      verification = started
      described_class.close_digital_id(verification, reason: :cancelled, actor: member)
      clear_enqueued_jobs

      expect { PurgeVerificationDocumentsJob.perform_now }.to have_enqueued_job(DeleteDigitalIdSessionJob).with(verification.id)
    end
  end

  describe "DigitalIdResultJob" do
    it "reads the result and moves the attempt" do
      verification = started
      provider.state = :approved
      provider.reading = digital_id_reading

      DigitalIdResultJob.perform_now(verification.id)

      expect(verification.reload).to be_awaiting_call
    end
  end

  describe "the member's email" do
    it "uses the digital ID text" do
      mail = VerificationMailer.status_changed(approved)

      expect(mail.subject).to include(I18n.t("verification.mailer.awaiting_call_digital_id.subject"))
    end
  end
end
