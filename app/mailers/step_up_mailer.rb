# frozen_string_literal: true

# The one-time code for a step-up (see SessionStepUp). The code goes through
# the queue as a LinkToken, so the queue row holds it encrypted.
class StepUpMailer < ApplicationMailer
  self.delivery_job = TokenMailDeliveryJob

  def code(user, code, action)
    @user = user
    @code = LinkToken.new(code).raw.scan(/.{1,4}/).join(" ")
    @purpose = StepUp.fetch(action).purpose
    @minutes = SessionStepUp::CODE_DURATION.in_minutes.to_i

    mail(
      to: @user.email,
      subject: env_subject("Your Weave confirmation code")
    )
  end

end
