# frozen_string_literal: true

# Sends one RevokerCall to the app. A 2xx answer ends the sign-in. Any other
# answer, a timeout or a blocked URL is a failed attempt, and the job tries
# again with a growing wait, for about 4 hours.
class CallRevokerJob < ApplicationJob
  class AttemptFailed < StandardError; end

  ATTEMPTS = 10

  queue_as :default
  # An app that is down holds a worker thread until the request times out. One
  # call at a time for each app, after the other waiting jobs (sign-in emails).
  queue_with_priority 10
  limits_concurrency to: 1, key: ->(call) { call.application_revoker_id }

  # Deleting a revoker deletes its calls, queued ones too.
  discard_on ActiveJob::DeserializationError

  retry_on AttemptFailed, wait: :polynomially_longer, attempts: ATTEMPTS do |job, error|
    call = RevokerCall.pending.find_by(id: job.arguments.first.id)
    call&.finish!("failed")
    Rails.logger.error("Session revoker gave up: #{error.message}")
  end

  def perform(call)
    # With the flag off, the call waits. SweepAppSignInsJob queues it again
    # once the flag is on.
    return unless call.pending? && AppSessionCheck.enabled?
    return call.finish!("cancelled") unless still_needed?(call)

    response = post(call)
    call.update!(attempts: call.attempts + 1, last_attempt_at: Time.current, response:)
    return call.delivered! if response[:status].to_i.between?(200, 299)

    raise AttemptFailed, "#{call.public_id} attempt #{call.attempts} failed: #{response[:error] || response[:status]}"
  end

  private

  # The member can get access back before a retry. A call without a sign-in is
  # for a deleted account or a test, so there is no access to check.
  def still_needed?(call)
    sign_in = call.app_sign_in
    sign_in.nil? || !AppAccess.usable?(sign_in.user, sign_in.application)
  end

  # A request that can't be built is a failed attempt too, so the log shows it.
  def post(call)
    OutboundPost.call(call.revoker.url, **call.revoker.builder.request(call))
  rescue => e
    OutboundPost.failure(e)
  end

end
