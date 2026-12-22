# frozen_string_literal: true

# Decides again on a digital ID attempt that waits (see
# VerificationFlow.pass_waiting_digital_id). With no id, it looks for the
# attempts that wait for a guardian and no longer have to, for example when
# the member turned 18. Running it twice changes nothing.
class SettleWaitingAttemptsJob < ApplicationJob
  queue_as :default

  retry_on DigitalIdProvider::Error, wait: :polynomially_longer, attempts: 5
  discard_on DigitalIdProvider::NotConfigured

  def perform(verification_id = nil)
    if verification_id
      verification = Verification.find_by(id: verification_id)
      VerificationFlow.pass_waiting_digital_id(verification) if verification
    else
      Verification.waiting_for_guardian.includes(:user).find_each do |waiting|
        self.class.perform_later(waiting.id) if VerificationFlow.guardian_wait_over?(waiting)
      end
    end
  end

end
