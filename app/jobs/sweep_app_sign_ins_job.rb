# frozen_string_literal: true

# Checks every open app sign-in (see AppSessionCheck), and queues a pending
# call again when its job was lost.
class SweepAppSignInsJob < ApplicationJob
  # Longer than the longest wait between two attempts of CallRevokerJob. A
  # second job for the same call does no harm: the event id is the same.
  LOST_AFTER = 3.hours
  SLOW_AFTER = 2.minutes

  queue_as :default

  def perform
    return unless AppSessionCheck.enabled?

    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    lost_calls.find_each do |call|
      call.touch # rubocop:disable Rails/SkipsModelValidations
      CallRevokerJob.perform_later(call)
    end
    AppSessionCheck.run

    seconds = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    Rails.logger.warn("SweepAppSignInsJob took #{seconds.round}s") if seconds > SLOW_AFTER
  end

  private

  # Calls to one app go out one at a time, so a call can also wait because many
  # others are before it. An app with a recent attempt still has its jobs.
  def lost_calls
    busy = RevokerCall.where(last_attempt_at: LOST_AFTER.ago..).select(:application_revoker_id)
    RevokerCall.pending.where(updated_at: ...LOST_AFTER.ago).where.not(application_revoker_id: busy)
  end

end
