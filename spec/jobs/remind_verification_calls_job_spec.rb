# frozen_string_literal: true

require "rails_helper"

RSpec.describe RemindVerificationCallsJob do
  include ActiveJob::TestHelper

  let(:member) { create(:user, :verified, first_name: "Ada") }
  let(:verifier) { create(:user, :identity_team) }
  let(:verification) { create(:verification, :awaiting_call, user: member) }
  let(:call_at) { Time.utc(2027, 1, 12, 20, 0) }

  # Books the call three days ahead, then clears the booking email.
  before { book(call_at, booked_at: call_at - 3.days) }

  def book(at, booked_at:)
    travel_to(booked_at) { perform_enqueued_jobs { VerificationFlow.schedule_call(verification, by: verifier, at:) } }
    ActionMailer::Base.deliveries.clear
  end

  # Runs the job at a time and returns the emails it sent.
  def run_at(time)
    before = ActionMailer::Base.deliveries.size
    travel_to(time) { perform_enqueued_jobs { described_class.perform_now } }
    ActionMailer::Base.deliveries.drop(before)
  end

  def recipients_at(time) = run_at(time).flat_map(&:to)

  it "emails the member and the verifier the day before and 15 minutes before, once each" do
    both = [member.email, verifier.email]

    expect(recipients_at(call_at - 24.hours - 1.minute)).to be_empty
    expect(recipients_at(call_at - 24.hours)).to match_array(both)
    expect(recipients_at(call_at - 23.hours)).to be_empty
    expect(recipients_at(call_at - 16.minutes)).to be_empty
    expect(recipients_at(call_at - 15.minutes)).to match_array(both)
    expect(recipients_at(call_at - 14.minutes)).to be_empty
    expect(recipients_at(call_at + 1.minute)).to be_empty

    events = verification.events.where(kind: "call_reminder_sent")
    expect(events.map { |event| event.data["reminder"] }).to eq(%w[day_before soon])
    expect(events.first.data["parties"]).to eq(%w[member verifier])
  end

  it "emails the guardian who consented for a member under 18" do
    member.update!(birthday: 15.years.before(call_at).to_date)
    consent = create(:guardian_consent, user: member, status: "granted", granted_at: 5.days.before(call_at), signed_name: "Grace Hopper")

    expect(recipients_at(call_at - 24.hours)).to contain_exactly(member.email, verifier.email, consent.guardian_email)
  end

  it "does not email a guardian who did not consent, or the guardian of an adult" do
    create(:guardian_consent, user: member, status: "granted", granted_at: 5.days.before(call_at), signed_name: "Grace Hopper")
    expect(recipients_at(call_at - 24.hours)).to contain_exactly(member.email, verifier.email)

    member.guardian_consents.first.update!(status: "pending")
    member.update!(birthday: 15.years.before(call_at).to_date)
    expect(recipients_at(call_at - 15.minutes)).to contain_exactly(member.email, verifier.email)
  end

  it "reminds again for the new time when the call moves" do
    run_at(call_at - 24.hours)
    book(call_at + 5.days, booked_at: call_at - 23.hours)

    expect(recipients_at(call_at - 15.minutes)).to be_empty
    expect(recipients_at(call_at + 4.days)).to contain_exactly(member.email, verifier.email)
  end

  it "sends only the second reminder for a call booked less than a day ahead" do
    book(call_at, booked_at: call_at - 3.hours)

    expect(recipients_at(call_at - 2.hours)).to be_empty
    expect(recipients_at(call_at - 15.minutes)).to contain_exactly(member.email, verifier.email)
  end

  it "sends one reminder, not two, when the job was down until just before the call" do
    expect(run_at(call_at - 10.minutes).map(&:subject)).to all(include(I18n.t("verification.mailer.call_reminder.subject.soon")))
    expect(recipients_at(call_at - 9.minutes)).to be_empty
  end

  it "does not email a verifier who left the identity team" do
    verifier.update!(identity_team: false)

    expect(recipients_at(call_at - 24.hours)).to eq([member.email])
  end

  it "sends nothing after the outcome is recorded" do
    verification.reload.update!(status: "failed", decision_reason: "No show.", decided_at: 1.day.before(call_at))

    expect(recipients_at(call_at - 15.minutes)).to be_empty
  end
end
