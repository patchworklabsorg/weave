# frozen_string_literal: true

# For request specs that are not about the step-up itself: gives the newest
# session of user a fresh proof for action (see StepUp::ACTIONS).
module StepUpHelpers
  def step_up_session(user, action)
    user.user_sessions.order(:id).last.record_step_up!(action: action)
  end
end

RSpec.configure do |config|
  config.include StepUpHelpers
end
