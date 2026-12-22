# frozen_string_literal: true

require "rails_helper"

RSpec.describe VerificationMailer do
  let(:member) { create(:user, :verified, first_name: "Ada") }

  describe "#status_changed" do
    it "gives the note after a document problem, and links the data page" do
      verification = create(:verification, user: member, status: "needs_resubmission", resubmission_note: "The photo is blurry.")

      mail = described_class.status_changed(verification)

      expect(mail.to).to eq([member.email])
      expect(mail.subject).to include(I18n.t("verification.mailer.needs_resubmission.subject"))
      expect(mail.body.encoded).to include("The photo is blurry.", Weave.data_page_url)
    end

    it "says the document is OK and that the team will agree a call time" do
      verification = create(:verification, :awaiting_call, user: member)

      mail = described_class.status_changed(verification)
      expect(mail.subject).to include(I18n.t("verification.mailer.awaiting_call.subject"))
      expect(mail.body.encoded).to include("email or Slack")
    end

    it "gives the call time in UTC when Weave does not know the member's time zone" do
      verification = create(:verification, :call_scheduled, user: member, call_scheduled_for: Time.zone.local(2026, 11, 3, 15, 30))

      expect(described_class.status_changed(verification).body.encoded).to include("November 3, 2026 at 3:30 PM UTC", "We do not record the call")
    end

    it "gives the call time in the time zone of the member's newest sign-in" do
      member.user_sessions.create!(timezone: "Europe/Berlin", expiration_at: 1.day.from_now, created_at: 2.days.ago)
      member.user_sessions.create!(timezone: "America/Los_Angeles", expiration_at: 1.day.from_now)
      verification = create(:verification, :call_scheduled, user: member, call_scheduled_for: Time.utc(2026, 11, 3, 15, 30))

      expect(described_class.status_changed(verification).body.encoded).to include("November 3, 2026 at 7:30 AM PST (15:30 UTC)")
    end

    it "gives the retry date after a fail" do
      verification = create(:verification, :failed, user: member)

      expect(described_class.status_changed(verification).body.encoded).to include(verification.retry_available_at.to_date.to_fs(:long))
    end

    it "says when the lead reviews the attempts" do
      verification = create(:verification, :failed, user: member, escalated_at: 1.hour.ago)

      expect(described_class.status_changed(verification).subject).to include(I18n.t("verification.mailer.escalated.subject"))
    end
  end

  describe "#call_reminder" do
    let(:verification) { create(:verification, :call_scheduled, user: member, call_scheduled_for: Time.utc(2026, 11, 3, 15, 30)) }

    before { member.user_sessions.create!(timezone: "America/Los_Angeles", expiration_at: 1.day.from_now) }

    it "gives the member the time in their zone and says what to bring" do
      mail = described_class.call_reminder(verification, member, "day_before")

      expect(mail.to).to eq([member.email])
      expect(mail.subject).to include("Reminder: your verification call")
      expect(mail.text_part.decoded).to include("November 3, 2026 at 7:30 AM PST (15:30 UTC)", "Have the same ID with you", "/verification")
    end

    it "does not ask for the ID on a digital ID call" do
      verification.update!(verification_method: "digital_id_call")

      expect(described_class.call_reminder(verification, member, "soon").text_part.decoded).to include("You do not need your ID")
    end

    it "gives the verifier the time in their own zone, with no member name" do
      verifier = create(:user, :identity_team)
      verifier.user_sessions.create!(timezone: "Europe/Berlin", expiration_at: 1.day.from_now)

      mail = described_class.call_reminder(verification, verifier, "soon")

      expect(mail.to).to eq([verifier.email])
      expect(mail.text_part.decoded).to include("4:30 PM CET", member.p_id, "/identity/verifications/#{verification.to_param}")
      expect(mail.body.encoded).not_to include("Ada")
    end

    it "gives the guardian the time in the member's zone, with no link to an account page" do
      consent = create(:guardian_consent, user: member, guardian_name: "Grace Hopper")

      mail = described_class.call_reminder(verification, consent, "day_before")

      expect(mail.to).to eq([consent.guardian_email])
      expect(mail.text_part.decoded).to include("Hi Grace Hopper", "Ada", "7:30 AM PST", "you must join the call")
      expect(mail.text_part.decoded).not_to include("/verification")
    end

    it "keeps the guardian's email history under the member, so account deletion finds it" do
      consent = create(:guardian_consent, user: member)

      expect { described_class.call_reminder(verification, consent, "soon").deliver_now }
        .to change { Ahoy::Message.where(user: member).count }.by(1)
    end
  end

  describe "#escalated" do
    it "tells the lead without the member's name" do
      verification = create(:verification, :failed, user: member, escalated_at: 1.hour.ago)
      lead = create(:user, :identity_lead)

      mail = described_class.escalated(verification, lead)

      expect(mail.to).to eq([lead.email])
      expect(mail.body.encoded).to include(member.p_id)
      expect(mail.body.encoded).not_to include("Ada")
    end
  end
end
