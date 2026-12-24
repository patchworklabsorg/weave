# frozen_string_literal: true

# The welcome messages a new member gets from the bot in Slack, one at a time:
#
#   joins the Slack   -> #start: the code of conduct
#   accepts, promoted -> #promoted: the first step of the scenario
#   presses "Next"    -> #advance: the next step
#
# The steps come from the member's scenario (OnboardingScenarios::Base#steps),
# the texts from config/locales/onboarding.en.yml.
#
# users.onboarding_step is the last message sent. It is nil for members who
# joined before this existed, so they never get the messages, and it makes a
# second click on the same button do nothing.
class OnboardingDialogue
  CODE_OF_CONDUCT = "code_of_conduct"
  # action_id of the "Next" button. Its value is the step it belongs to.
  NEXT_ACTION = "onboarding_next"

  def initialize(user, service: SlackService.new)
    @user = user
    @service = service
    @scenario = user.onboarding_scenario
  end

  def start
    # First, so that a DM that fails does not end the dialogue: the member can
    # accept on /slack too.
    @user.update_columns(onboarding_step: CODE_OF_CONDUCT) # rubocop:disable Rails/SkipsModelValidations
    run_hook(:before_first_message)
    @service.post_code_of_conduct(@user.slack_id, form: @user.name_missing?)
  end

  # The member accepted and is a full member. The first step goes out in a job, so
  # Slack trouble there can be retried on its own.
  def promoted
    return unless @user.onboarding_step == CODE_OF_CONDUCT

    run_hook(:after_promotion)
    OnboardingStepJob.perform_later(@user.slack_id, from: CODE_OF_CONDUCT)
  end

  # Sends the step after `from`. Does nothing when that is not the member's
  # current step or there is no next one. A Slack error puts the step back and
  # is raised, so the job or a second click can try again.
  def advance(from:)
    step = step_after(from)
    return if step.nil? || !move(from, step)

    begin
      @service.post_dm(@user.slack_id, **message(step))
    rescue
      move(step, from)
      raise
    end
  end

  # Takes the button off a message the member is done with.
  def close(step, channel:, ts:)
    return unless step_keys.include?(step)

    @service.update_dm(channel:, ts:, **message(step, button: false))
  end

  private

  def step_keys = @scenario.steps.map(&:to_s)

  def step_after(from)
    return step_keys.first if from == CODE_OF_CONDUCT

    index = step_keys.index(from)
    step_keys[index + 1] if index
  end

  # One UPDATE, so of two jobs for the same step only one sends.
  def move(from, to)
    User.where(id: @user.id, onboarding_step: from).update_all(onboarding_step: to) == 1 # rubocop:disable Rails/SkipsModelValidations
  end

  def message(step, button: true)
    # Slack refuses a header over 150 characters.
    first_name = @user.name_missing? ? "there" : @user.first_name.truncate(50)
    values = { first_name:, label: @scenario.label, **@service.channel_mentions }
    title = I18n.t("onboarding.steps.#{step}.title", **values)
    paragraphs = I18n.t("onboarding.steps.#{step}.body", **values).split(/\n{2,}/)

    views = CodeOfConductSlackViews
    blocks = [views.header(title), *paragraphs.map { |paragraph| views.section(paragraph) }]
    if button && step_after(step)
      blocks << { type: "actions", elements: [{ type: "button", text: views.plain(I18n.t("onboarding.next")), action_id: NEXT_ACTION, value: step }] }
    end
    # The header is plain_text. The notification text is not.
    { text: SlackService.escape(title), blocks: }
  end

  def run_hook(name)
    @scenario.public_send(name)
  rescue => e
    Rails.logger.error "[OnboardingDialogue] #{@scenario.class.name}##{name} failed for user #{@user.id}: #{e.message}"
  end

end
