# frozen_string_literal: true

require "rails_helper"

RSpec.describe AppSessionCheck do
  include ActiveJob::TestHelper

  let(:sign_in) { create(:app_sign_in) }
  let(:user) { sign_in.user }
  let(:application) { sign_in.application }
  let!(:revoker) { create(:application_revoker, application:) }

  def take_access_away = application.update!(access_policy: "restricted")

  before { Flipper.enable(:session_revokers) }

  it "queues one call for a member who lost access, however often it runs" do
    take_access_away

    expect { 2.times { described_class.run } }.to have_enqueued_job(CallRevokerJob).once

    expect(RevokerCall.sole).to have_attributes(app_sign_in: sign_in, revoker:, reason: "access_removed", subject: user.p_id, email: nil)
  end

  it "calls nothing while the member may use the app" do
    expect { described_class.run }.not_to change(RevokerCall, :count)
  end

  it "calls nothing when the flag is off, the sign-in ended, or the app has no revoker" do
    take_access_away
    Flipper.disable(:session_revokers)
    described_class.run
    Flipper.enable(:session_revokers)
    sign_in.update!(ended_at: Time.current)
    described_class.run
    sign_in.update!(ended_at: nil)
    revoker.destroy!
    described_class.run

    expect(RevokerCall.count).to eq(0)
  end

  it "checks only the sign-ins it is given" do
    take_access_away

    described_class.run(AppSignIn.where(user_id: user.id + 1))

    expect(RevokerCall.count).to eq(0)
  end

  it "sends the sub the app got, and the email only when the app got it" do
    sign_in.update!(subject: "PWL1OLD", email_shared: true)
    take_access_away

    described_class.run

    expect(RevokerCall.sole).to have_attributes(subject: "PWL1OLD", email: user.email)
  end

  it "calls for a locked account, although the app itself is open to everyone" do
    user.update_columns(locked_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

    described_class.run

    expect(RevokerCall.sole.reason).to eq("account_inactive")
  end

  it "waits before it repeats a call that failed for good, unless the revoker changed" do
    take_access_away
    described_class.run
    RevokerCall.sole.finish!("failed")

    described_class.run
    expect(RevokerCall.count).to eq(1)

    travel(1.minute) do
      revoker.update!(url: "https://wiki.example.com/fixed")
      described_class.run
    end
    expect(RevokerCall.count).to eq(2)

    RevokerCall.pending.sole.finish!("failed")
    travel(7.hours) { described_class.run }
    expect(RevokerCall.count).to eq(3)
  end

  describe "triggers" do
    it "runs when a user loses access to an app that holds no live token" do
      take_access_away
      RevokeLostAppAccessJob.perform_now(user_id: user.id)

      expect(RevokerCall.sole.app_sign_in).to eq(sign_in)
    end

    it "runs for every member of an app that changed" do
      take_access_away
      RevokeLostAppAccessJob.perform_now(application_id: application.id)

      expect(RevokerCall.count).to eq(1)
    end

    it "runs when an account is locked" do
      expect { user.lock! }.to have_enqueued_job(RevokeLostAppAccessJob).with(user_id: user.id)
    end

    it "queues a call that outlives a deleted account" do
      expect { user.destroy! }.to have_enqueued_job(CallRevokerJob).once

      expect(AppSignIn.exists?(sign_in.id)).to be(false)
      expect(RevokerCall.sole).to have_attributes(reason: "account_deleted", app_sign_in_id: nil, subject: user.p_id, status: "pending")
    end

    it "names the address on the app's email domain when the account is deleted" do
      application.update!(email_domains: ["corp.example"])
      create(:email_address, user:, email: "ada@corp.example", confirmed_at: Time.current)
      sign_in.update!(email_shared: true)

      user.reload.destroy!

      expect(RevokerCall.sole.email).to eq("ada@corp.example")
    end

    it "does not break a deletion while a call is already pending" do
      take_access_away
      described_class.run

      expect { user.destroy! }.not_to change(RevokerCall, :count)
      expect(RevokerCall.sole).to have_attributes(app_sign_in_id: nil, status: "pending", subject: user.p_id)
    end

    it "finds a membership that expired before the row is removed" do
      group = create(:group)
      membership = create(:group_membership, group:, user:, expires_at: 1.hour.from_now)
      ApplicationAccessGrant.create!(application:, grantee: group)
      take_access_away
      SweepAppSignInsJob.perform_now
      expect(RevokerCall.count).to eq(0)

      travel(2.hours) { SweepAppSignInsJob.perform_now }

      expect(membership.reload).to be_persisted
      expect(RevokerCall.sole.reason).to eq("access_removed")
    end
  end

  it "queues a pending call again when its job was lost" do
    take_access_away
    described_class.run
    call = RevokerCall.sole
    clear_enqueued_jobs

    SweepAppSignInsJob.perform_now
    expect(CallRevokerJob).not_to have_been_enqueued

    travel(4.hours) { SweepAppSignInsJob.perform_now }
    expect(CallRevokerJob).to have_been_enqueued.with(call).once
  end

  it "does not queue a call again that waits behind other calls to the same app" do
    take_access_away
    described_class.run
    other = RevokerCall.start_test(revoker, user)
    clear_enqueued_jobs

    travel(4.hours) do
      other.update!(last_attempt_at: 1.minute.ago)
      SweepAppSignInsJob.perform_now
    end
    expect(CallRevokerJob).not_to have_been_enqueued
  end
end
