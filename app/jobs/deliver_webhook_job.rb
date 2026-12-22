# frozen_string_literal: true

# POSTs one WebhookDelivery to its webhook (see WebhookDispatcher).
#
# A 2xx answer is a success. Any other answer, a timeout or a blocked URL
# (WebhookUrlGuard) is a failed attempt: it counts against the webhook, which
# Service::Webhook#record_failure! turns off after 10 failures in a row, and
# the job tries again with a growing wait. After ATTEMPTS the delivery is
# failed. OutboundPost sends the request.
#
# Each attempt signs the body again with a new timestamp. The event id stays
# the same, so the receiver can drop a delivery it already handled.
class DeliverWebhookJob < ApplicationJob
  class AttemptFailed < StandardError; end

  ATTEMPTS = 8

  queue_as :default

  # Deleting a webhook deletes its deliveries, queued ones too.
  discard_on ActiveJob::DeserializationError

  retry_on AttemptFailed, wait: :polynomially_longer, attempts: ATTEMPTS do |job, _error|
    delivery = job.arguments.first.reload
    delivery.finish!("failed") if delivery.pending?
  end

  def perform(delivery)
    return unless delivery.pending?

    # A fresh row: the failure count decides when the webhook turns off.
    webhook = delivery.webhook.reload
    return delivery.finish!("cancelled") unless webhook.active? && webhook.service.active?

    response = attempt(delivery, webhook)
    if response[:status].to_i.between?(200, 299)
      delivery.finish!("delivered", delivered_at: Time.current)
      webhook.record_trigger!
      webhook.reset_failures!
    else
      webhook.record_failure!
      # The 10th failure in a row turns the webhook off and cancels this
      # delivery with the others: no retry.
      return unless webhook.active?

      raise AttemptFailed, "Webhook #{webhook.public_id} attempt #{delivery.attempts} failed: #{response[:error] || response[:status]}"
    end
  end

  private

  def attempt(delivery, webhook)
    response = post(delivery, webhook)
    delivery.update!(url: webhook.url, attempts: delivery.attempts + 1, last_attempt_at: Time.current,
                     response: response)
    response
  end

  # A request that can't be signed is a failed attempt too.
  def post(delivery, webhook)
    OutboundPost.call(webhook.url, headers: headers(delivery, webhook), body: delivery.payload)
  rescue => e
    OutboundPost.failure(e)
  end

  def headers(delivery, webhook)
    timestamp = Time.current.to_i.to_s
    {
      "Content-Type"      => "application/json",
      "X-Weave-Event"     => delivery.event,
      "X-Weave-Event-Id"  => delivery.event_id,
      "X-Weave-Delivery"  => delivery.public_id,
      "X-Weave-Timestamp" => timestamp,
      "X-Weave-Signature" => WebhookDispatcher.signature(webhook.secret_token, timestamp, delivery.payload)
    }
  end

end
