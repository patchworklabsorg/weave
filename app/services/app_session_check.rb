# frozen_string_literal: true

# Finds members who are still signed in to an app that they may no longer use,
# and queues a call to the app's revoker (see docs/SESSION_REVOKERS.md).
#
# RevokeLostAppAccessJob runs it right after a change. SweepAppSignInsJob runs
# it for everyone every 5 minutes, which catches a loss of access that no
# change announces, such as a membership that expires.
module AppSessionCheck
  FLAG = :session_revokers
  # A call that failed for good (after hours of retries) starts again after
  # this time, or as soon as an admin changes the revoker.
  RETRY_FAILED_AFTER = 6.hours

  class << self
    def enabled? = Flipper.enabled?(FLAG)

    def run(sign_ins = AppSignIn.all)
      return unless enabled?

      due(sign_ins).includes(:user, application: :revoker).find_each(batch_size: 500) do |sign_in|
        next if AppAccess.usable?(sign_in.user, sign_in.application)

        RevokerCall.start(sign_in, reason: sign_in.user.can_authenticate? ? "access_removed" : "account_inactive")
      end
    end

    # Called while the account still exists. The calls outlive it.
    def account_deleted(user)
      return unless enabled?

      user.app_sign_ins.open.joins(application: :revoker).find_each do |sign_in|
        RevokerCall.start(sign_in, reason: "account_deleted")
      end
    end

    private

    # Open sign-ins of apps with a revoker, without a call that is pending or
    # that failed a short time ago.
    def due(sign_ins)
      recent = RevokerCall.joins(:revoker).where("revoker_calls.app_sign_in_id = app_sign_ins.id")
      failed = recent.failed.where("revoker_calls.updated_at > ?", RETRY_FAILED_AFTER.ago)
                     .where("revoker_calls.updated_at > application_revokers.updated_at")
      sign_ins.open.joins(application: :revoker).where.not(recent.pending.arel.exists).where.not(failed.arel.exists)
    end

  end
end
