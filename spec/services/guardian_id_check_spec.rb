# frozen_string_literal: true

require "rails_helper"

RSpec.describe GuardianIdCheck do
  include ActiveJob::TestHelper

  let(:member) { create(:user, :verified, :minor, legal_first_name: "Ada", legal_last_name: "Hopper") }
  let(:consent) { create(:guardian_consent, :granted, user: member) }
  let(:return_url) { "https://weave.example/guardian-id-check/return" }
  let!(:provider) { use_fake_digital_id_provider }
  # The guardian of the factory signs as "Grace Hopper".
  let(:guardian_reading) { digital_id_reading(legal_name: "Grace Brewster Hopper", date_of_birth: Date.new(1980, 12, 9)) }

  before { active_key_set_without_holders }

  def started
    described_class.start(consent, return_url:)
    consent.reload
  end

  def finish(reading, state: :approved)
    started
    provider.state = state
    provider.reading = reading
    described_class.refresh(consent)
    consent.reload
  end

  describe ".offered?" do
    it "is true for a granted consent of a member under 18 with the digital ID path" do
      expect(described_class.offered?(consent)).to be(true)
    end

    it "is false without the flag, without a grant, for an adult, and when the setting is off" do
      expect(described_class.offered?(create(:guardian_consent, user: member))).to be(false)
      expect(described_class.offered?(create(:guardian_consent, :granted, user: create(:user, :verified)))).to be(false)

      allow(DigitalIdUsage).to receive(:config).and_return(DigitalIdUsage.config.merge(no_call_for_minors: false))
      expect(described_class.offered?(consent)).to be(false)

      allow(DigitalIdUsage).to receive(:config).and_call_original
      Flipper.enable(DigitalIdProvider::OFF_FLAG)
      expect(described_class.offered?(consent)).to be(false)
    end
  end

  describe ".start" do
    it "opens a session with the public id of the consent and counts the check" do
      url = nil
      expect { url = described_class.start(consent, return_url:) }.to have_enqueued_job(DigitalIdUsageJob)

      expect(url).to eq("https://id.example/session/open")
      expect(provider.started.last).to include(verification: consent, return_url:)
      expect(consent.reload).to have_attributes(digital_id_provider: "fake", digital_id_checks: 1)
      expect(consent).to be_id_check_open
      expect(DigitalIdUsage.checks_this_month).to eq(1)
    end

    it "deletes the session from before when the guardian opens the check again" do
      first = started.digital_id_session_id

      described_class.start(consent, return_url:)

      expect(provider.deleted).to eq([first])
      expect(consent.reload.digital_id_checks).to eq(2)
    end

    it "stops after the third check" do
      3.times { finish(guardian_reading, state: :declined) }

      expect(described_class.offered?(consent)).to be(false)
      expect(described_class.start(consent, return_url:)).to be_nil
    end

    it "deletes its new session and records nothing when a start at the same time won" do
      allow(provider).to receive(:start).and_wrap_original do |original, *args, **kwargs|
        GuardianConsent.where(id: consent.id).update_all(digital_id_session_id: "other-start", digital_id_checks: 1) # rubocop:disable Rails/SkipsModelValidations
        original.call(*args, **kwargs)
      end

      expect(described_class.start(consent, return_url:)).to be_nil
      expect(consent.reload).to have_attributes(digital_id_session_id: "other-start", digital_id_checks: 1)
      expect(provider.deleted.size).to eq(1)
    end

    it "is not offered, and a pass does not count, while the consent waits for an admin review" do
      finish(guardian_reading)
      expect(member.reload).to be_guardian_id_checked

      consent.update!(flags: ["same_device"])
      expect(member.reload).not_to be_guardian_id_checked

      consent.update!(id_checked_at: nil, id_check_result: nil)
      expect(described_class.offered?(consent)).to be(false)
    end

    it "returns nil when the provider can't be reached" do
      provider.error = DigitalIdProvider::Error.new("down")

      expect(described_class.start(consent, return_url:)).to be_nil
      expect(consent.reload.digital_id_session_id).to be_nil
    end
  end

  describe "a revoke" do
    it "deletes the session and the face template at the provider, also when an admin revokes" do
      started

      expect { GuardianConsentFlow.revoke(consent, by: create(:user, :superadmin)) }
        .to have_enqueued_job(DeleteGuardianIdSessionJob).with(consent.id)
        .and have_enqueued_job(EraseDigitalIdFacesJob).with(consent.public_id)
    end
  end

  describe ".refresh" do
    it "records a pass for an adult whose ID has the signed name, and deletes the session" do
      started

      provider.state = :approved
      provider.reading = guardian_reading
      expect { described_class.refresh(consent) }.to have_enqueued_job(DeleteGuardianIdSessionJob).with(consent.id)

      expect(consent.reload).to have_attributes(id_check_result: "passed")
      expect(consent).to be_id_checked
      expect(member.reload).to be_guardian_id_checked
      expect(described_class.offered?(consent)).to be(false)
    end

    it "stores no value from the ID" do
      finish(guardian_reading)

      stored = consent.attributes.values.compact.map(&:to_s) + consent.versions.map { |version| version.attributes.to_s }
      expect(stored.join(" ")).not_to include("Brewster", "1980-12-09", "C01X00T47")
    end

    it "does not pass a person under 18" do
      expect(finish(digital_id_reading(legal_name: "Grace Hopper", date_of_birth: 17.years.ago.to_date)))
        .to have_attributes(id_check_result: "under_18", id_checked_at: nil)
    end

    it "does not pass an ID in a different name, or a signature of one word" do
      expect(finish(digital_id_reading(legal_name: "Erika Mustermann"))).to have_attributes(id_check_result: "name_mismatch", id_checked_at: nil)

      consent.update!(signed_name: "Grace")
      expect(finish(guardian_reading)).to have_attributes(id_check_result: "name_mismatch")
    end

    it "records a declined check, and the guardian can try again" do
      expect(finish(nil, state: :declined)).to have_attributes(id_check_result: "declined", id_checked_at: nil)
      expect(described_class.offered?(consent)).to be(true)
    end

    it "changes nothing while the provider has no result, and nothing on a second read" do
      started
      expect(described_class.refresh(consent)).to be(false)

      finish(guardian_reading)
      expect(described_class.refresh(consent)).to be(false)
    end

    it "changes nothing for a consent that was taken back" do
      started
      consent.record_revoke!
      provider.state = :approved
      provider.reading = guardian_reading

      expect(described_class.refresh(consent)).to be(false)
      expect(consent.reload.id_checked_at).to be_nil
    end
  end

  describe "the member's verification" do
    def member_reading
      digital_id_reading(legal_name: "Ada Hopper", date_of_birth: member.birthday, document_number: "M1", place_of_birth: nil)
    end

    def member_attempt
      verification = VerificationFlow.submit(member, document: nil, document_type: nil, verification_method: "digital_id_call").verification
      VerificationFlow.start_digital_id(verification, return_url:)
      provider.state = :approved
      provider.reading = member_reading
      VerificationFlow.refresh_digital_id(verification.reload)
      provider.state = :pending
      verification.reload
    end

    it "passes with no call when the guardian passed first" do
      finish(guardian_reading)

      verification = member_attempt

      expect(verification).to have_attributes(status: "verified", guardian_consent: consent, guardian_attended: false, verifier: nil)
      expect(verification.events.find_by(kind: "decided").data).to include("automatic" => true, "guardian_id_checked" => true)
      expect(member.reload).to be_identity_verified
    end

    it "waits for the call when the guardian did not pass, and passes when the guardian does" do
      verification = member_attempt
      expect(verification).to be_awaiting_call

      started
      provider.state = :approved
      # The fake provider gives one reading for every session: the member's
      # for the attempt, then the guardian's for the consent.
      allow(provider).to receive(:check) do |subject|
        DigitalIdProvider::Check.new(state: :approved, reading: subject.is_a?(GuardianConsent) ? guardian_reading : member_reading)
      end
      described_class.refresh(consent)

      expect(verification.reload).to have_attributes(status: "verified", guardian_consent: consent)
      expect(verification.events.where(kind: "digital_id_passed").count).to eq(1)
    end

    it "waits for the guardian's check, not for a call" do
      verification = nil
      expect { verification = member_attempt }.to have_enqueued_job(NotifyIdentityTeamJob).with("digital_id_waits_for_guardian", anything)

      expect(verification).to have_attributes(status: "awaiting_call", digital_id_hold: "guardian")
      expect(verification).to be_no_call_hold
      expect(VerificationMailer.status_changed(verification).subject).to include(I18n.t("verification.mailer.awaiting_guardian_digital_id.subject"))
    end

    it "gets a call when the guardian asks for one, and still passes when the guardian does the check later" do
      consent
      verification = member_attempt

      expect { described_class.choose_call(consent) }.to have_enqueued_job(NotifyIdentityTeamJob).with("guardian_call", verification, actor: nil)
      expect(verification.reload.digital_id_hold).to eq("call")
      expect(described_class.choose_call(consent)).to be(false)

      allow(provider).to receive(:check) do |subject|
        DigitalIdProvider::Check.new(state: :approved, reading: subject.is_a?(GuardianConsent) ? guardian_reading : member_reading)
      end
      started
      described_class.refresh(consent)
      expect(verification.reload).to have_attributes(status: "verified", digital_id_hold: nil)
    end

    it "gets a call at once when the guardian asked before the member's check" do
      described_class.choose_call(consent)

      expect(member_attempt.digital_id_hold).to eq("call")
    end

    it "gets a call when the guardian used every try" do
      consent
      verification = member_attempt
      2.times { finish(nil, state: :declined) }
      expect(verification.reload.digital_id_hold).to eq("guardian")

      finish(nil, state: :declined)
      expect(verification.reload.digital_id_hold).to eq("call")
    end

    it "gets a call when an admin records the consent offline" do
      verification = member_attempt
      expect(verification.digital_id_hold).to eq("guardian")

      result = nil
      expect do
        result = GuardianConsentFlow.record_offline(member, guardian_name: "Grace Hopper", guardian_email: "grace@example.org",
                                                            recorded_by: create(:user, :superadmin), note: "Signed form on file.")
      end.to have_enqueued_job(NotifyIdentityTeamJob).with("guardian_call", verification, actor: nil)
      expect(result.consent).to be_offline
      expect(described_class.call_needed?(member)).to be(true)
      expect(verification.reload.digital_id_hold).to eq("call")
    end

    it "does not pass after a verifier asked for a call" do
      verification = member_attempt
      expect(VerificationFlow.request_call(verification, by: create(:user, :identity_team))).to be(true)
      allow(provider).to receive(:check) do |subject|
        DigitalIdProvider::Check.new(state: :approved, reading: subject.is_a?(GuardianConsent) ? guardian_reading : member_reading)
      end

      started
      described_class.refresh(consent)

      expect(consent.reload).to be_id_checked
      expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "requested_call")
    end

    describe "a wait that must not get stuck" do
      def both_readings
        ->(subject) { DigitalIdProvider::Check.new(state: :approved, reading: subject.is_a?(GuardianConsent) ? guardian_reading : member_reading) }
      end

      it "tries again in a job when the provider does not answer after the guardian passed" do
        consent
        verification = member_attempt
        started
        allow(provider).to receive(:check) { |s| s.is_a?(GuardianConsent) ? both_readings.call(s) : raise(DigitalIdProvider::Error, "down") }

        expect { described_class.refresh(consent) }.to have_enqueued_job(SettleWaitingAttemptsJob).with(verification.id)
        expect(verification.reload.digital_id_hold).to eq("guardian")

        allow(provider).to receive(:check, &both_readings)
        SettleWaitingAttemptsJob.perform_now(verification.id)
        expect(verification.reload).to be_verified
      end

      it "gets a call when the account changed while it waited" do
        consent
        verification = member_attempt
        started
        allow(provider).to receive(:check) do |s|
          s.is_a?(GuardianConsent) ? both_readings.call(s) : DigitalIdProvider::Check.new(state: :approved, reading: digital_id_reading(legal_name: "Other Name"))
        end

        described_class.refresh(consent)

        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: "call")
        expect(verification.events.last.data).to eq("reason" => "no_automatic_pass")
      end

      it "settles in the hourly run when the member turned 18, and leaves the others" do
        verification = member_attempt
        expect { SettleWaitingAttemptsJob.perform_now }.not_to have_enqueued_job(SettleWaitingAttemptsJob).with(verification.id)

        allow(provider).to receive(:check, &both_readings)
        travel_to(member.birthday + 18.years + 1.day) do
          expect { SettleWaitingAttemptsJob.perform_now }.to have_enqueued_job(SettleWaitingAttemptsJob).with(verification.id)
          SettleWaitingAttemptsJob.perform_now(verification.id)
        end
        expect(verification.reload).to have_attributes(status: "verified", digital_id_hold: nil)
      end

      it "decides again when the guardian asked for a call while the attempt was saved" do
        consent
        allow(described_class).to receive(:call_needed?).and_return(false, true)

        expect { member_attempt }.to have_enqueued_job(SettleWaitingAttemptsJob)
      end

      it "never gives a hold to an attempt from before the holds, and still passes it" do
        consent
        verification = member_attempt
        verification.update_columns(digital_id_hold: nil) # rubocop:disable Rails/SkipsModelValidations

        VerificationFlow.pass_waiting_digital_id(verification)
        expect(verification.reload).to have_attributes(status: "awaiting_call", digital_id_hold: nil)

        started
        allow(provider).to receive(:check, &both_readings)
        described_class.refresh(consent)
        expect(verification.reload).to be_verified
      end

      it "does the same when an admin records a verified guardian in place of the review" do
        consent.update!(flags: ["quick_grant"])

        expect { GuardianConsentFlow.verify(consent, by: create(:user, :superadmin), note: "Signed form and a call.") }
          .to have_enqueued_mail(GuardianConsentMailer, :id_check_ready).with(consent)
      end

      it "emails the guardian when the review of a flagged consent opens the check" do
        consent.update!(flags: ["quick_grant"])

        expect { GuardianConsentFlow.review(consent, by: create(:user, :superadmin), note: "Spoke with the guardian.") }
          .to have_enqueued_mail(GuardianConsentMailer, :id_check_ready).with(consent)
        expect(GuardianConsentMailer.id_check_ready(consent).body.encoded).to include("confirm who you are")
      end
    end

    it "passes a waiting attempt when an admin reviews a flagged consent the guardian passed" do
      finish(guardian_reading)
      consent.update!(flags: ["same_device"])
      allow(provider).to receive(:check) do |subject|
        DigitalIdProvider::Check.new(state: :approved, reading: subject.is_a?(GuardianConsent) ? guardian_reading : member_reading)
      end
      verification = member_attempt
      expect(verification).to be_awaiting_call

      GuardianConsentFlow.review(consent.reload, by: create(:user, :superadmin), note: "Spoke with the guardian.")

      expect(verification.reload).to have_attributes(status: "verified", guardian_consent: consent)
    end

    it "keeps a booked call" do
      verification = member_attempt
      verification.update_columns(status: "call_scheduled", call_scheduled_for: 2.days.from_now) # rubocop:disable Rails/SkipsModelValidations

      finish(guardian_reading)

      expect(verification.reload).to be_call_scheduled
    end

    it "ends with the consent: a new guardian needs a new check" do
      finish(guardian_reading)
      consent.record_revoke!

      expect(member.reload).not_to be_guardian_id_checked
      expect(DigitalIdUsage.no_call_for?(member)).to be(false)
    end
  end

  describe "the delete job" do
    it "deletes a session with a result, and keeps one that the guardian can still finish" do
      session_id = started.digital_id_session_id
      DeleteGuardianIdSessionJob.perform_now(consent.id)
      expect(provider.deleted).to be_empty

      provider.state = :declined
      described_class.refresh(consent)
      DeleteGuardianIdSessionJob.perform_now(consent.id)

      expect(provider.deleted).to eq([session_id])
      expect(provider.kept_faces).to eq(session_id => 365)
      expect(consent.reload.digital_id_deleted_at).to be_present
    end

    it "keeps no face template when the consent no longer stands" do
      described_class.start(consent, return_url:)
      session_id = consent.reload.digital_id_session_id
      GuardianConsentFlow.revoke(consent)

      DeleteGuardianIdSessionJob.perform_now(consent.id)

      expect(provider.kept_faces).to eq(session_id => nil)
    end

    it "tells the team when the provider puts the check in its own review" do
      create(:verification, user: member)
      described_class.start(consent, return_url:)
      provider.state = :review

      expect { expect(described_class.refresh(consent.reload)).to be(false) }
        .to have_enqueued_job(NotifyIdentityTeamJob).with("guardian_id_in_review", member.latest_verification)
      expect(consent.reload).to be_id_check_open
    end

    it "deletes a session that got no result in a week" do
      started.update_columns(digital_id_started_at: 8.days.ago) # rubocop:disable Rails/SkipsModelValidations

      expect { PurgeGuardianConsentsJob.perform_now }.to have_enqueued_job(DeleteGuardianIdSessionJob).with(consent.id)
      DeleteGuardianIdSessionJob.perform_now(consent.id)

      expect(consent.reload.digital_id_deleted_at).to be_present
    end
  end
end
