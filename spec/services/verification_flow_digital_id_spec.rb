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

  before do
    active_key_set_without_holders
    # These examples are about the path with the call (see "no call for adults" below).
    allow(DigitalIdUsage).to receive(:no_call_for?).and_return(false)
  end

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

  def decide(verification, outcome: "verified", **) = described_class.decide_digital_id(verification, by: verifier, outcome:, **)

  describe ".submit" do
    it "makes an attempt with no image and no pre-review notice" do
      result = nil
      expect { result = submit }.not_to have_enqueued_job(NotifyIdentityTeamJob)

      expect(result).to be_success
      expect(result.verification).to have_attributes(status: "submitted", verification_method: "digital_id_call", document_type: nil)
      expect(result.verification.id_document).not_to be_attached
    end

    it "refuses a member with the off flag, and only that member" do
      Flipper.enable_actor(DigitalIdProvider::OFF_FLAG, member)

      expect(DigitalIdProvider.available_to?(create(:user))).to be(true)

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

    it "deletes its new session, without a privacy erasure, when a start at the same time won" do
      verification = submit.verification
      allow(provider).to receive(:start).and_wrap_original do |original, *args, **kwargs|
        Verification.where(id: verification.id).update_all(digital_id_session_id: "other-start") # rubocop:disable Rails/SkipsModelValidations
        original.call(*args, **kwargs)
      end

      expect(described_class.start_digital_id(verification, return_url:)).to be_nil
      expect(verification.reload.digital_id_session_id).to eq("other-start")
      expect(provider.deleted.size).to eq(1)
      expect(provider.kept_faces.values).to all(be_present)
    end

    it "returns nil when the provider can't be reached, and reads the balance again" do
      verification = submit.verification
      provider.error = DigitalIdProvider::Error.new("down")

      expect { expect(described_class.start_digital_id(verification, return_url:)).to be_nil }.to have_enqueued_job(DigitalIdUsageJob)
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
      expect(verification.events.last).to have_attributes(kind: "digital_id_passed", data: { "provider" => "fake", "document_type" => "passport", "waits_for" => "call" })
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

      result = nil
      expect { result = decide(verification, country_of_birth: "de") }.to have_enqueued_job(DeleteDigitalIdSessionJob).with(verification.id)

      expect(result).to be_success
      expect(verification.reload).to have_attributes(status: "verified", verifier:, age_consistent: true, region_consistent: nil,
                                                     decision_reason: I18n.t("verification.digital_id.call_reason", provider: "Fake ID"))
      expect(seen).to have_attributes(document_number: "C01X00T47", legal_name: "Erika Mustermann", country_of_birth: "DE",
                                      national_id_absent: true, country_of_birth_absent: false)
    ensure
      ActiveSupport::Notifications.unsubscribe(subscription)
    end

    it "needs the provider's values for a pass, but not for a fail" do
      verification = scheduled
      provider.error = DigitalIdProvider::Error.new("down")

      expect { decide(verification) }.to raise_error(DigitalIdProvider::Error)
      expect(verification.reload).to be_call_scheduled
      expect(decide(verification, outcome: "failed", reason: "Another person was on the call.")).to be_success
    end

    it "asks for the country of birth only when the place of birth names none" do
      verification = scheduled
      expect(decide(verification).errors.keys).to eq([:identifiers_country_of_birth])

      provider.reading = digital_id_reading(place_of_birth: "Berlin, Germany")
      expect(decide(verification)).to be_success
    end

    it "keeps the country that the ID names over a typed one" do
      identifiers = described_class.digital_id_identifiers(digital_id_reading(place_of_birth: "Berlin, Germany"), country_of_birth: "FR")

      expect(identifiers.country_of_birth).to eq("DE")
    end

    it "counts no place of birth on the ID as not shown" do
      verification = scheduled
      provider.reading = digital_id_reading(place_of_birth: nil)

      expect(decide(verification)).to be_success
    end

    it "lets the verifier give the US state that the provider did not find" do
      reading = digital_id_reading(document_type: "driving_licence", issuing_country: "US", place_of_birth: nil)

      expect(described_class.digital_id_identifiers(reading)).not_to be_valid
      expect(described_class.digital_id_identifiers(reading, issuing_region: "vt")).to be_valid
    end

    it "records US residency from a US license with a US address" do
      verification = scheduled
      provider.reading = digital_id_reading(document_type: "driving_licence", issuing_country: "US", issuing_region: "VT", place_of_birth: nil)

      expect(decide(verification)).to be_success
      expect(ResidencyFlow.current_check(member)).to have_attributes(us_resident: true, us_state: "VT", evidence_type: "id_document",
                                                                     decided_by: verifier)
    end

    it "gives no residency result from a passport, or from a state that the verifier typed" do
      verification = scheduled
      provider.reading = digital_id_reading(document_type: "driving_licence", issuing_country: "US", place_of_birth: nil)

      expect(decide(verification, issuing_region: "VT")).to be_success
      expect(member.reload.us_residency_status).to eq("needs_check")
    end

    it "needs a reason for a fail" do
      expect(decide(scheduled, outcome: "failed").errors.keys).to eq([:reason])
    end

    it "does not pass when the account changed after the check" do
      verification = scheduled
      member.update_columns(legal_last_name: "Other") # rubocop:disable Rails/SkipsModelValidations

      expect(decide(verification, country_of_birth: "DE").errors.keys).to eq([:identifiers_legal_name])
    end

    it "still needs the guardian on the call of a member under 18" do
      verification = scheduled
      member.update_columns(birthday: 16.years.ago.to_date) # rubocop:disable Rails/SkipsModelValidations
      provider.reading = digital_id_reading(date_of_birth: member.birthday)

      expect(decide(verification, country_of_birth: "DE").errors).to include(:guardian_attended)
    end
  end

  describe "DeleteDigitalIdSessionJob" do
    it "keeps no face template for a deleted account, and deletes the templates from before" do
      verification = started
      session_id = verification.digital_id_session_id
      described_class.close_digital_id(verification, reason: :cancelled, actor: member)
      weave_id = member.p_id

      perform_enqueued_jobs { DeletionPipeline.run!(create(:deletion_request, :approved, user: member)) }

      expect(provider.kept_faces).to eq(session_id => nil)
      expect(provider.erased).to eq([weave_id])
    end

    it "deletes the provider's copy of a closed attempt one time" do
      verification = started
      session_id = verification.digital_id_session_id
      described_class.close_digital_id(verification, reason: :cancelled, actor: member)

      2.times { DeleteDigitalIdSessionJob.perform_now(verification.id) }

      expect(provider.deleted).to eq([session_id])
      expect(provider.kept_faces).to eq(session_id => 365)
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

  describe "no call for adults" do
    before { allow(DigitalIdUsage).to receive(:no_call_for?).and_call_original }

    def approve(reading, verification = started)
      provider.state = :approved
      provider.reading = reading
      described_class.refresh_digital_id(verification)
      verification.reload
    end

    it "verifies an adult at once, with the hashes in the Knot and no verifier" do
      verification = started

      expect { approve(digital_id_reading(place_of_birth: "Berlin, Germany"), verification) }
        .to have_enqueued_job(DeleteDigitalIdSessionJob).with(verification.id)
        .and have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_verified", verification)
        .and have_enqueued_mail(VerificationMailer, :status_changed)

      expect(verification).to have_attributes(status: "verified", verifier: nil, call_scheduled_for: nil, document_type: "passport")
      expect(verification).to be_automatic_pass
      expect(member.reload).to be_identity_verified
      expect(verification.knot).to be_present
      expect(verification.events.find_by(kind: "decided").data).to include("outcome" => "verified", "automatic" => true)
    end

    it "does not count a pass with no call as met by another verifier" do
      approve(digital_id_reading(place_of_birth: "Berlin, Germany"))

      check = IdentityGovernance.preconditions(member.reload).find { |item| item.key == :verified }
      expect(check).to have_attributes(met: false, detail: include("no call"))
    end

    it "counts no place of birth on the ID as not shown" do
      expect(approve(digital_id_reading(place_of_birth: nil))).to be_verified
    end

    it "records US residency from a US license with a US address, and nothing from a passport" do
      licence = digital_id_reading(document_type: "driving_licence", issuing_country: "US", issuing_region: "VT", place_of_birth: nil)
      verification = approve(licence)

      expect(verification).to be_verified
      expect(member.reload.us_residency_status).to eq("us_resident")

      other = create(:user, :verified, legal_first_name: "Erika", legal_last_name: "Mustermann", birthday: Date.new(1990, 8, 12))
      attempt = described_class.submit(other, document: nil, document_type: nil, verification_method: "digital_id_call").verification
      described_class.start_digital_id(attempt, return_url:)
      approve(digital_id_reading(document_number: "X99", place_of_birth: nil), attempt.reload)

      expect(other.reload.us_residency_status).to eq("needs_check")
    end

    describe ".skip_call, for an attempt from before the holds" do
      def old_attempt(place: "Berlin, Germany")
        verification = approve(digital_id_reading(place_of_birth: "Berlin"))
        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations
        provider.reading = digital_id_reading(place_of_birth: place)
        verification
      end

      it "verifies the member with no call, and records who skipped it" do
        verification = old_attempt

        expect(described_class.skip_call(verification, by: verifier)).to be_success

        expect(verification.reload).to have_attributes(status: "verified", verifier: nil)
        expect(verification.events.find_by(kind: "call_skip_requested").actor).to eq(verifier)
      end

      it "gives the attempt a hold when a value is missing" do
        verification = old_attempt(place: "Berlin")

        expect(described_class.skip_call(verification, by: verifier)).to be_success
        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "details")
      end

      it "keeps the call when the Knot finds a match" do
        verification = old_attempt
        allow(KnotLinker).to receive(:pass_errors).and_return({ base: "match" })

        described_class.skip_call(verification, by: verifier)
        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "call")
      end

      it "changes nothing when the provider does not answer" do
        verification = old_attempt
        provider.error = DigitalIdProvider::Error.new("down")

        expect { described_class.skip_call(verification, by: verifier) }.to raise_error(DigitalIdProvider::Error)
        expect(verification.reload.digital_id_hold).to be_nil
      end

      it "reads the provider one time, so a failure can't leave the attempt half way" do
        verification = old_attempt
        expect(provider).to receive(:check).once.and_call_original

        described_class.skip_call(verification, by: verifier)
      end

      it "waits for the guardian of a member under 18, and passes when the guardian passed" do
        member.update_columns(birthday: 16.years.ago.to_date) # rubocop:disable Rails/SkipsModelValidations
        consent = create(:guardian_consent, :granted, user: member)
        verification = approve(digital_id_reading(date_of_birth: member.birthday, place_of_birth: nil))
        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations
        described_class.skip_call(verification, by: verifier)
        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "guardian")

        consent.update!(id_checked_at: Time.current, id_check_result: "passed")
        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations
        described_class.skip_call(verification, by: verifier)
        expect(verification.reload).to be_verified
      end

      it "refuses the member, a person outside the team and a verifier who failed the member" do
        verification = old_attempt
        allow(member).to receive(:identity_team).and_return(true)
        expect(described_class.skip_call(verification, by: member)).not_to be_success
        expect(described_class.skip_call(verification, by: create(:user))).not_to be_success
        allow(described_class).to receive(:excluded_verifier_ids).and_return([verifier.id])
        expect(described_class.skip_call(verification, by: verifier)).not_to be_success
        expect(verification.reload.digital_id_hold).to be_nil
      end

      it "refuses an attempt with a call that a verifier asked for, and a booked call" do
        verification = old_attempt
        described_class.request_call(verification, by: verifier)
        expect(described_class.skip_call(verification, by: verifier)).not_to be_success

        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations
        described_class.schedule_call(verification, by: verifier, at: 1.day.from_now)
        expect(described_class.skip_call(verification, by: verifier)).not_to be_success
        expect(verification.reload).to be_call_scheduled
      end
    end

    describe "a value that the provider could not read" do
      def waiting = approve(digital_id_reading(place_of_birth: "Berlin"))

      def give(verification, by: verifier, **values) = described_class.give_digital_id_details(verification, by:, **values)

      it "waits for the team with no email to the member, and passes when a verifier types it" do
        verification = started
        expect { approve(digital_id_reading(place_of_birth: "Berlin"), verification) }
          .to have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_needs_details", verification)
        expect(verification).to have_attributes(status: "awaiting_call", digital_id_hold: "details")

        expect(give(verification, country_of_birth: "de")).to be_success

        expect(verification.reload).to have_attributes(status: "verified", verifier: nil, digital_id_hold: nil)
        expect(verification).to be_automatic_pass
        event = verification.events.find_by(kind: "digital_id_details_given")
        expect(event).to have_attributes(actor: verifier, data: { "fields" => ["country_of_birth"] })
      end

      it "passes with the US state of a licence" do
        reading = digital_id_reading(document_type: "driving_licence", issuing_country: "US", issuing_region: nil, place_of_birth: nil)
        verification = approve(reading)
        expect(verification.digital_id_hold).to eq("details")

        expect(give(verification, issuing_region: "VT")).to be_success
        expect(verification.reload).to be_verified
      end

      it "refuses a wrong or empty value, the member, a person outside the team, and a verifier who failed the member" do
        verification = waiting
        expect(give(verification, country_of_birth: "Germany").errors[:base]).to eq(I18n.t("verification.team.details_missing"))
        expect(give(verification).errors[:base]).to eq(I18n.t("verification.team.details_missing"))
        expect(give(verification, by: create(:user), country_of_birth: "DE").errors[:base]).to eq(I18n.t("verification.team.not_allowed"))
        allow(member).to receive(:identity_team).and_return(true)
        expect(give(verification, by: member, country_of_birth: "DE").errors[:base]).to eq(I18n.t("verification.team.not_allowed"))
        allow(described_class).to receive(:excluded_verifier_ids).and_return([verifier.id])
        expect(give(verification, country_of_birth: "DE").errors[:base]).to eq(I18n.t("verification.team.failed_before"))

        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "details")
      end

      it "gets a call when the Knot finds a match with the value" do
        verification = waiting
        allow(KnotLinker).to receive(:pass_errors).and_return({ base: "match" })

        expect { expect(give(verification, country_of_birth: "DE")).to be_success }
          .to have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_passed", verification)

        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "call")
        expect(verification.events.where(kind: "digital_id_details_given")).to be_empty
      end

      it "takes no value after a verifier asked for a call" do
        verification = waiting
        expect(described_class.request_call(verification, by: member)).to be(false)
        expect { expect(described_class.request_call(verification, by: verifier)).to be(true) }
          .to have_enqueued_mail(VerificationMailer, :status_changed)
        expect(described_class.request_call(verification, by: verifier)).to be(false)

        expect(give(verification, country_of_birth: "DE").errors[:base]).to eq(I18n.t("verification.team.no_details_needed"))
      end

      it "does not pass by itself after a verifier asked for a call" do
        verification = waiting
        described_class.request_call(verification, by: verifier)

        expect(described_class.pass_waiting_digital_id(verification)).to be(false)
        expect(verification.reload).to be_awaiting_call
        expect(verification.events.find_by(kind: "call_requested")).to have_attributes(actor: verifier, data: { "reason" => "verifier" })
      end
    end

    it "keeps the call for a member under 18" do
      member.update_columns(birthday: 16.years.ago.to_date) # rubocop:disable Rails/SkipsModelValidations

      expect(approve(digital_id_reading(date_of_birth: member.birthday, place_of_birth: nil))).to be_awaiting_call
    end

    it "keeps the call when the same document is in the Knot of another account" do
      first = create(:user, :verified, legal_first_name: "Erika", legal_last_name: "Mustermann", birthday: Date.new(1990, 8, 12))
      attempt = described_class.submit(first, document: nil, document_type: nil, verification_method: "digital_id_call").verification
      described_class.start_digital_id(attempt, return_url:)
      expect(approve(digital_id_reading(place_of_birth: nil), attempt.reload)).to be_verified

      verification = approve(digital_id_reading(place_of_birth: nil))

      expect(verification).to be_awaiting_call
      expect(member.reload).not_to be_identity_verified
    end

    it "keeps the call when the setting is off" do
      allow(DigitalIdUsage).to receive(:config).and_return(DigitalIdUsage.config.merge(no_call_for_adults: false))

      expect(approve(digital_id_reading(place_of_birth: nil))).to be_awaiting_call
    end
  end

  describe "the country of birth in a reading" do
    it "comes only from a text that names the country" do
      {
        "Berlin, Germany" => "DE", "ESP" => "ES", "VERMONT, U.S.A." => "US", "France" => "FR",
        "Madrid" => nil, "Georgia" => nil, nil => nil
      }.each do |place, country|
        expect(digital_id_reading(place_of_birth: place).country_of_birth).to eq(country), "#{place.inspect} should give #{country.inspect}"
      end
      expect(digital_id_reading(issuing_country: "US", place_of_birth: "Vermont").country_of_birth).to eq("US")
      # Georgia is a state and a country, so a person decides.
      expect(digital_id_reading(issuing_country: "US", place_of_birth: "Georgia").country_of_birth).to be_nil
      expect(digital_id_reading(issuing_country: "US", place_of_birth: "TBILISI, GEORGIA").country_of_birth).to be_nil
      expect(digital_id_reading(issuing_country: "US", place_of_birth: "GEORGIA, U.S.A.").country_of_birth).to eq("US")
    end
  end

  describe "the member's email" do
    it "uses the digital ID text" do
      mail = VerificationMailer.status_changed(approved)

      expect(mail.subject).to include(I18n.t("verification.mailer.awaiting_call_digital_id.subject"))
    end
  end
end
