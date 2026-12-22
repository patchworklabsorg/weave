# frozen_string_literal: true

require "rails_helper"

RSpec.describe OnboardingScenarios do
  it "finds a page by its slug, in any case" do
    expect(described_class.find("Staff")).to eq(described_class::Staff)
    expect(described_class.find("nope")).to be_nil
    expect(described_class.find(nil)).to be_nil
  end

  it "uses the default for a user with no page, and for a page that was removed" do
    expect(described_class.for(build(:user))).to be_a(described_class::Default)
    expect(described_class.for(build(:user, signup_scenario: "summer-2026"))).to be_a(described_class::Default)
  end

  it "keeps a person whose page brings no Slack off the /slack page" do
    user = create(:user, :verified)
    expect(user).to be_onboarding_pending

    allow(described_class).to receive(:for).with(user).and_return(instance_double(described_class::Default, provision_slack?: false))
    expect(user).not_to be_onboarding_pending
  end

  it "has unique slugs" do
    slugs = described_class.all.filter_map(&:slug)
    expect(slugs).to eq(slugs.uniq)
  end

  # A typo in a scenario must fail here, not in a job after someone joined.
  described_class.all.each do |scenario_class| # rubocop:disable Rails/FindEach -- a list of classes
    describe scenario_class do
      let(:scenario) { scenario_class.new(build(:user)) }

      it "gives answers that Slack and the signup form can use" do
        expect(scenario_class::GUEST_TIERS).to include(scenario.guest_tier)
        expect(scenario.starter_channels).to be_empty if scenario.guest_tier == :single_channel
        expect(SlackService::DEFAULT_CHANNELS.keys).to include(*scenario.promotion_channels, *scenario.starter_channels)
        expect(User.new).to respond_to(*scenario.permitted_params)
      end

      it "has all its texts" do
        values = { first_name: "Ada", label: scenario.label, **SlackService.new.channel_mentions }
        texts = [scenario.headline, scenario.subtitle, scenario.label.to_s]
        texts += scenario.steps.flat_map { |step| %w[title body].map { |part| I18n.t("onboarding.steps.#{step}.#{part}", raise: true, **values) } }

        expect(texts.grep(/translation missing/i)).to be_empty
      end
    end
  end
end
