# frozen_string_literal: true

require "rails_helper"

RSpec.describe CodeOfConductRequestJob do
  let(:slack) { instance_double(SlackService, configured?: true, post_code_of_conduct: true) }
  let!(:user) { create(:user, :verified, first_name: "ada", slack_id: "U1", slack_membership: "member") }

  before { allow(SlackService).to receive(:new).and_return(slack) }

  it "sends a Slack DM and an email, and records the request" do
    expect(slack).to receive(:post_code_of_conduct)
      .with("U1", title: a_string_including("Code of Conduct"), paragraphs: include("Hi Ada,"), form: false)

    expect { described_class.perform_now(user.id) }
      .to have_enqueued_mail(UserMailer, :code_of_conduct_request)

    expect(user.reload.slack_coc_requested_at).to be_present
  end

  it "escapes the name for Slack, not for the email" do
    user.update!(first_name: "A&<!channel>")
    expect(slack).to receive(:post_code_of_conduct)
      .with("U1", title: anything, paragraphs: include("Hi A&amp;&lt;!Channel&gt;,"), form: false)

    described_class.perform_now(user.id)

    expect(described_class.paragraphs(user)).to include("Hi A&<!Channel>,")
  end

  it "sends the onboarding text to a new guest" do
    user.update!(slack_membership: "pending")
    expect(slack).to receive(:post_code_of_conduct)
      .with("U1", title: "👋 One more step to join Patchwork Labs", paragraphs: include(a_string_including("#start-here")), form: false)

    expect { described_class.perform_now(user.id, reason: :onboarding) }
      .to have_enqueued_mail(UserMailer, :code_of_conduct_request).with(user, deadline: nil, reason: :onboarding)
  end

  it "uses the form button when the name is missing" do
    user.update!(first_name: "NOTSET", last_name: "NOTSET")
    expect(slack).to receive(:post_code_of_conduct)
      .with("U1", title: anything, paragraphs: include("Hi there,", a_string_including("don't have your name")), form: true)

    described_class.perform_now(user.id)
  end

  it "includes the deadline when one is given" do
    expect(slack).to receive(:post_code_of_conduct)
      .with("U1", title: anything, paragraphs: include(a_string_including("Please accept by November 1, 2026.")), form: false)

    described_class.perform_now(user.id, deadline: Date.new(2026, 11, 1))
  end

  it "still sends the email when Slack fails" do
    allow(slack).to receive(:post_code_of_conduct).and_raise(Slack::Web::Api::Errors::SlackError, "channel_not_found")

    expect { described_class.perform_now(user.id) }.to have_enqueued_mail(UserMailer, :code_of_conduct_request)
  end

  it "skips someone who already accepted" do
    user.update!(slack_coc_accepted_at: 1.day.ago)

    expect { described_class.perform_now(user.id) }.not_to have_enqueued_mail(UserMailer, :code_of_conduct_request)
  end

  it "skips someone already asked, unless it is a reminder" do
    user.update!(slack_coc_requested_at: 1.week.ago)

    expect { described_class.perform_now(user.id) }.not_to have_enqueued_mail(UserMailer, :code_of_conduct_request)
    expect { described_class.perform_now(user.id, reminder: true) }.to have_enqueued_mail(UserMailer, :code_of_conduct_request)
  end

  it "skips an account that can't sign in" do
    user.update!(locked_at: Time.current)

    expect { described_class.perform_now(user.id) }.not_to have_enqueued_mail(UserMailer, :code_of_conduct_request)
  end

  describe "refresh" do
    before do
      user.update!(slack_coc_requested_at: 1.hour.ago, slack_coc_messages: [{ channel: "D1", ts: "1.2" }, { channel: "D1", ts: "3.4" }])
      allow(slack).to receive(:update_code_of_conduct)
    end

    it "rewrites every DM already sent, and sends no new DM or email" do
      expect(slack).not_to receive(:post_code_of_conduct)
      %w[1.2 3.4].each do |ts|
        expect(slack).to receive(:update_code_of_conduct)
          .with(channel: "D1", ts: ts, slack_user_id: "U1", title: anything,
                paragraphs: include(a_string_including("November 1, 2026")), form: false)
      end

      expect { described_class.perform_now(user.id, deadline: Date.new(2026, 11, 1), refresh: true) }
        .not_to have_enqueued_mail(UserMailer, :code_of_conduct_request)
    end

    it "keeps going when one update fails" do
      allow(slack).to receive(:update_code_of_conduct).with(hash_including(ts: "1.2"))
                                                      .and_raise(Slack::Web::Api::Errors::SlackError, "message_not_found")

      expect(slack).to receive(:update_code_of_conduct).with(hash_including(ts: "3.4"))

      described_class.perform_now(user.id, refresh: true)
    end

    it "leaves the DMs of someone who already accepted alone" do
      user.update!(slack_coc_accepted_at: 1.minute.ago)
      expect(slack).not_to receive(:update_code_of_conduct)

      described_class.perform_now(user.id, refresh: true)
    end
  end
end
