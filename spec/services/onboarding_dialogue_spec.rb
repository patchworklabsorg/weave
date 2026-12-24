# frozen_string_literal: true

require "rails_helper"

RSpec.describe OnboardingDialogue do
  include ActiveJob::TestHelper

  let(:user) { create(:user, slack_id: "U1", first_name: "Ada") }
  let(:service) do
    instance_double(SlackService, configured?: true, post_code_of_conduct: true, post_dm: true, update_dm: true,
                                  promote_to_member: { ok: true }, channel_mentions: SlackService.new.channel_mentions)
  end
  let(:dialogue) { described_class.new(user, service:) }

  let(:sent) { [] }

  before do
    allow(SlackService).to receive(:new).and_return(service)
    allow(service).to receive(:post_dm) { |_id, **message| sent << message }
  end

  def button(blocks) = blocks.find { |block| block[:type] == "actions" }&.dig(:elements, 0)

  it "goes from the code of conduct through every step, once each" do
    expect(service).to receive(:post_code_of_conduct).with("U1", form: false)
    dialogue.start

    perform_enqueued_jobs(only: OnboardingStepJob) { SlackCodeOfConductAcceptedJob.perform_now("U1") }
    expect(sent.pluck(:text)).to eq(["Say hello"])

    while (next_button = button(sent.last[:blocks]))
      expect(next_button[:action_id]).to eq("onboarding_next")
      OnboardingStepJob.perform_now("U1", from: next_button[:value], message: { channel: "D1", ts: "1.2" })
    end

    expect(sent.pluck(:text)).to eq(["Say hello", "Find your way around", "Get help"])
    expect(user.reload.onboarding_step).to eq("get_help")
  end

  it "tells people from a team page that an admin still adds the role" do
    user.update!(signup_scenario: "contractor", onboarding_step: "code_of_conduct")

    dialogue.advance(from: "code_of_conduct")

    expect(sent.sole[:text]).to eq("You're in, Ada!")
    expect(sent.sole[:blocks].to_s).to include("through the Contractor page", "#identity-help")
  end

  it "also welcomes a new joiner who is a full member already" do
    user.update!(slack_membership: "member")
    dialogue.start

    expect { SlackCodeOfConductAcceptedJob.perform_now("U1") }
      .to have_enqueued_job(OnboardingStepJob).with("U1", from: "code_of_conduct").and have_enqueued_job(JoinSlackChannelsJob).with("U1")
  end

  it "sends nothing to a member who joined before the welcome messages existed" do
    user.update!(slack_membership: "member")

    expect { SlackCodeOfConductAcceptedJob.perform_now("U1") }.not_to have_enqueued_job
  end

  it "ignores a second click and a step that does not exist" do
    user.update!(onboarding_step: "find_your_way")

    dialogue.advance(from: "say_hello")
    dialogue.advance(from: "<!channel>")

    expect(sent).to be_empty
  end

  it "takes the button off the message that was answered" do
    user.update!(onboarding_step: "say_hello")
    expect(service).to receive(:update_dm) do |channel:, ts:, text:, blocks:|
      expect([channel, ts, text]).to eq(["D1", "1.2", "Say hello"])
      expect(button(blocks)).to be_nil
    end

    OnboardingStepJob.perform_now("U1", from: "say_hello", message: { channel: "D1", ts: "1.2" })
  end

  it "stays on the step when Slack refuses the message, so it can be sent again" do
    user.update!(onboarding_step: "say_hello")
    allow(service).to receive(:post_dm).and_raise(Slack::Web::Api::Errors::SlackError, "ratelimited")

    expect { dialogue.advance(from: "say_hello") }.to raise_error(Slack::Web::Api::Errors::SlackError)

    expect(user.reload.onboarding_step).to eq("say_hello")
  end

  # The header is plain_text, which Slack shows as written.
  it "escapes a name in the notification text, not in the header" do
    user.update!(first_name: "A&<b>", signup_scenario: "staff", onboarding_step: "code_of_conduct")

    dialogue.advance(from: "code_of_conduct")

    expect(sent.sole[:text]).to include("A&amp;&lt;b&gt;")
    expect(sent.sole[:blocks].first.dig(:text, :text)).to include("A&<b>")
  end

  it "keeps the header within Slack's limit for a very long name" do
    user.update!(first_name: "A" * 300, signup_scenario: "staff", onboarding_step: "code_of_conduct")

    dialogue.advance(from: "code_of_conduct")

    expect(sent.sole[:text].length).to be <= 150
  end

  describe "hooks" do
    let(:scenario) { OnboardingScenarios::Default.new(user) }

    before { allow(user).to receive(:onboarding_scenario).and_return(scenario) }

    it "runs them, and an error in one does not stop the messages" do
      ran = []
      %i[before_first_message after_promotion].each do |hook|
        allow(scenario).to receive(hook) do
          ran << hook
          raise "boom"
        end
      end
      expect(service).to receive(:post_code_of_conduct)

      dialogue.start
      expect { dialogue.promoted }.to have_enqueued_job(OnboardingStepJob).with("U1", from: "code_of_conduct")
      expect(ran).to eq(%i[before_first_message after_promotion])
    end
  end
end
