# frozen_string_literal: true

# Adds a new full Slack member to the member channels of their signup page (see
# OnboardingScenarios::Base#promotion_channels and SlackService#member_channels). SlackCodeOfConductAcceptedJob enqueues it
# after a promotion.
#
# A channel that fails (rate limit, expired admin session) is tried again
# later on its own, up to ATTEMPTS times, with a longer wait each time.
class JoinSlackChannelsJob < ApplicationJob
  queue_as :default

  ATTEMPTS = 5

  # channels nil means every member channel. attempt counts the runs so far.
  def perform(slack_user_id, channels = nil, attempt: 1)
    service = SlackService.new
    return unless service.configured?

    channels ||= service.member_channels(scenario_for(slack_user_id).promotion_channels)
    failed = service.add_to_channels(slack_user_id, channels)
    return if failed.empty?

    if attempt < ATTEMPTS
      self.class.set(wait: (attempt**2).minutes).perform_later(slack_user_id, failed.keys, attempt: attempt + 1)
    else
      Rails.logger.error "Gave up adding #{slack_user_id} to Slack channels: #{failed.inspect}"
    end
  end

  private

  # A Slack user can have no Weave account.
  def scenario_for(slack_user_id)
    User.find_by(slack_id: slack_user_id)&.onboarding_scenario || OnboardingScenarios::Default.new
  end

end
