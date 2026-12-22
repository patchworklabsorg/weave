# frozen_string_literal: true

# Step-up state of a User::Session: the last fresh proof of identity, and the
# emailed code that can give it.
#
# A proof counts for one action only (see StepUp::ACTIONS) and for
# STEP_UP_DURATION. A code counts for the session and the action it was asked
# for, once, for CODE_DURATION and at most MAX_CODE_ATTEMPTS tries.
module SessionStepUp
  extend ActiveSupport::Concern

  STEP_UP_DURATION = 15.minutes
  CODE_DURATION = 10.minutes
  CODE_COOLDOWN = 1.minute
  # Eight digits and not six: with a new code each minute and five tries for
  # each, a stolen session must still have no real chance to guess one.
  CODE_DIGITS = 8
  MAX_CODE_ATTEMPTS = 5

  def recently_stepped_up?(for_action:)
    last_step_up_action == for_action.to_s && last_step_up_at.present? && last_step_up_at > STEP_UP_DURATION.ago
  end

  def record_step_up!(action:)
    update!(last_step_up_at: Time.current, last_step_up_action: action.to_s,
            step_up_code_digest: nil, step_up_code_sent_at: nil, step_up_code_attempts: 0)
  end

  # Uses the proof up. The time stays, because the person did prove who they
  # are then (see #authenticated_at).
  def clear_step_up!
    update!(last_step_up_action: nil)
  end

  # When the person last proved who they are in this session.
  def authenticated_at = [created_at, last_step_up_at].compact.max

  # rubocop:disable Rails/SkipsModelValidations -- each is one conditional UPDATE

  # A new code, or nil when one was sent less than CODE_COOLDOWN ago. The
  # conditional UPDATE lets only one of two requests at the same time through.
  # A new code replaces the one before it.
  def issue_step_up_code!(action:)
    code = SecureRandom.random_number(10**CODE_DIGITS).to_s.rjust(CODE_DIGITS, "0")
    issued = own_row.where("step_up_code_sent_at IS NULL OR step_up_code_sent_at <= ?", CODE_COOLDOWN.ago)
                    .update_all(step_up_code_digest: step_up_digest(action, code), step_up_code_sent_at: Time.current, step_up_code_attempts: 0)
    code if issued == 1
  end

  # True when the code is right. The try is counted before the comparison, and
  # a right code is taken out in one statement, so requests at the same time
  # cannot get extra tries or use a code twice.
  def consume_step_up_code!(action:, code:)
    live = own_row.where(step_up_code_sent_at: CODE_DURATION.ago..)
    return false if live.where(step_up_code_attempts: ...MAX_CODE_ATTEMPTS)
                        .update_all("step_up_code_attempts = step_up_code_attempts + 1").zero?

    digest = step_up_digest(action, code.to_s.gsub(/\D/, ""))
    live.where(step_up_code_digest: digest).update_all(step_up_code_digest: nil) == 1
  end

  # rubocop:enable Rails/SkipsModelValidations

  private

  def own_row = self.class.where(id: id)

  # Keyed, because a plain hash of eight digits can be reversed by trying them
  # all.
  def step_up_digest(action, code)
    key = Rails.application.key_generator.generate_key("step-up code", 32)
    OpenSSL::HMAC.hexdigest("SHA256", key, "#{id}:#{action}:#{code}")
  end
end
