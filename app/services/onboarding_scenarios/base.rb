# frozen_string_literal: true

module OnboardingScenarios
  # What every signup source answers. Override only what differs. The texts
  # are in config/locales/onboarding.en.yml.
  class Base
    # The extra fields a signup form can ask for, and the parameters each one
    # permits. Every form asks for CORE_PARAMS.
    FORM_FIELDS = {
      referral: %i[referral_source referral_source_detail],
      legal_name: %i[legal_first_name legal_last_name],
      phone_number: %i[phone_number]
    }.freeze
    CORE_PARAMS = %i[first_name last_name email birthday].freeze

    # Everyone joins the Slack as a guest and becomes a full member when they
    # accept the code of conduct, so full membership is not a choice here.
    GUEST_TIERS = %i[single_channel multi_channel].freeze

    # The /join/:slug path segment. nil: only /signup.
    def self.slug = nil

    attr_reader :user

    # user is nil on the signup form.
    def initialize(user = nil)
      @user = user
    end

    delegate :slug, to: :class

    # Short name, shown as a badge on the signup and Slack pages. nil: none.
    def label = nil

    def headline = I18n.t("onboarding.scenarios.default.headline")
    def subtitle = I18n.t("onboarding.scenarios.default.subtitle")

    def form_fields = %i[referral]

    def permitted_params = CORE_PARAMS + FORM_FIELDS.fetch_values(*form_fields).flatten

    # false: Weave sends no Slack invite on its own and does not send the
    # person to the /slack page. They can still ask for an invite there.
    def provision_slack? = true

    # Slack access until the code of conduct is accepted (see GUEST_TIERS).
    def guest_tier = :single_channel

    # Channels a multi-channel guest sees next to the code-of-conduct channel,
    # as SlackService::DEFAULT_CHANNELS names. Slack allows a single-channel
    # guest no others.
    def starter_channels = []

    # Channels a new full member joins, as SlackService::DEFAULT_CHANNELS names.
    def promotion_channels = SlackService::DEFAULT_CHANNELS.keys

    # The welcome messages after the promotion, in order. Each is a key of
    # onboarding.steps in the locale file (see OnboardingDialogue).
    def steps = %i[say_hello find_your_way get_help]

    # Hooks. An error in one is logged and stops nothing. Two accepts at the
    # same moment can run after_promotion twice, so make it idempotent.

    # Before the first Slack message (the code of conduct).
    def before_first_message; end

    # After the person accepted the code of conduct and is a full member.
    def after_promotion; end

  end
end
