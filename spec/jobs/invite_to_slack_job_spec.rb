# frozen_string_literal: true

require "rails_helper"

RSpec.describe InviteToSlackJob do
  let(:service) do
    instance_double(SlackService, configured?: true, find_user_by_email: nil, guest_channels: nil,
                                  invite_to_workspace: { ok: true, already_member: false })
  end

  before { allow(SlackService).to receive(:new).and_return(service) }

  it "invites a new member as a single-channel guest and records the invite" do
    user = create(:user, :verified)
    expect(service).to receive(:invite_to_workspace)
      .with(hash_including(email: user.email, guest: :single_channel))

    described_class.perform_now(user.id)

    expect(user.reload.slack_invited_at).to be_present
  end

  describe "with another signup page" do
    let(:user) { create(:user, :verified) }

    def use_scenario(**answers)
      scenario = OnboardingScenarios::Default.new(user)
      allow(scenario).to receive_messages(**answers)
      allow(OnboardingScenarios).to receive(:for).and_return(scenario)
    end

    it "sends no invite on its own when the page brings no Slack" do
      use_scenario(provision_slack?: false)
      expect(service).not_to receive(:invite_to_workspace)

      described_class.perform_now(user.id)
    end

    it "still sends an invite that a person asked for" do
      use_scenario(provision_slack?: false)
      expect(service).to receive(:invite_to_workspace)

      described_class.perform_now(user.id, requested: true)
    end

    it "uses the guest tier and the channels of the page" do
      use_scenario(guest_tier: :multi_channel, starter_channels: %w[code])
      allow(service).to receive(:guest_channels).with(:multi_channel, %w[code]).and_return(%w[C0COC C1])
      expect(service).to receive(:invite_to_workspace).with(hash_including(guest: :multi_channel, channels: %w[C0COC C1]))

      described_class.perform_now(user.id)
    end
  end

  it "invites a member under 18 without guardian consent" do
    user = create(:user, :verified, :minor)
    expect(service).to receive(:invite_to_workspace)

    described_class.perform_now(user.id)

    expect(user.reload.slack_invited_at).to be_present
  end

  it "doesn't invite a member whose age Weave doesn't know" do
    user = create(:user, :verified, birthday: nil)
    expect(service).not_to receive(:invite_to_workspace)

    described_class.perform_now(user.id)
  end

  it "doesn't invite someone who is already a full member" do
    user = create(:user, :verified, slack_id: "U1", slack_membership: "member")
    expect(service).not_to receive(:invite_to_workspace)

    described_class.perform_now(user.id)
  end

  it "doesn't invite a guest who is already linked to a Slack account, even under a new email" do
    user = create(:user, :verified, email: "new@example.com", slack_id: "U1", slack_membership: "pending")
    allow(service).to receive(:linked_account_kept?).with("U1").and_return(true)
    expect(service).not_to receive(:invite_to_workspace)

    expect { described_class.perform_now(user.id, resend: true) }.to have_enqueued_job(SyncUserToSlackJob).with(user.id)
  end

  it "invites someone whose linked Slack account was deactivated" do
    user = create(:user, :verified, slack_id: "U1", slack_membership: "pending")
    allow(service).to receive(:linked_account_kept?).with("U1").and_return(false)
    expect(service).to receive(:invite_to_workspace)

    described_class.perform_now(user.id)
  end
end
