# frozen_string_literal: true

# Sends a new member the next welcome message in Slack (see
# OnboardingDialogue). from is the step they finished. message is the DM whose
# button they pressed, as { channel:, ts: }: its button goes away.
class OnboardingStepJob < ApplicationJob
  queue_as :default

  retry_on Slack::Web::Api::Errors::TooManyRequestsError, attempts: 10,
                                                          wait: ->(executions) { [executions * 30, 300].min }
  retry_on Slack::Web::Api::Errors::SlackError, Slack::Web::Api::Errors::ServerError,
           wait: :polynomially_longer, attempts: 5

  def perform(slack_user_id, from:, message: nil)
    user = User.find_by(slack_id: slack_user_id) if slack_user_id.present?
    return unless user

    service = SlackService.new
    return unless service.configured?

    dialogue = OnboardingDialogue.new(user, service:)
    dialogue.advance(from:)
    close(dialogue, from, message) if message
  end

  private

  # A live button that is left behind does nothing, so this is not retried.
  def close(dialogue, step, message)
    dialogue.close(step, channel: message[:channel], ts: message[:ts])
  rescue => e
    Rails.logger.error "[OnboardingStepJob] Could not close #{message.inspect}: #{e.message}"
  end

end
