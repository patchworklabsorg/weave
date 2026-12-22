# frozen_string_literal: true

module Revokers
  # A signed JSON POST, in the format of the service webhooks (see
  # docs/SESSION_REVOKERS.md and docs/WEBHOOKS.md).
  module Webhook
    EVENT = "app_access.revoked"

    # The headers and body for one attempt. Each attempt has a new timestamp
    # and signature. The body stays the same.
    def self.request(call)
      revoker = call.revoker
      timestamp = Time.current.to_i.to_s
      body = {
        id: call.public_id, type: EVENT, created_at: call.created_at.iso8601(3),
        data: { sub: call.subject, email: call.email, client_id: revoker.application.uid, reason: call.reason }
      }.to_json

      headers = {
        "Content-Type"      => "application/json",
        "X-Weave-Event"     => EVENT,
        "X-Weave-Event-Id"  => call.public_id,
        "X-Weave-Delivery"  => call.public_id,
        "X-Weave-Timestamp" => timestamp,
        "X-Weave-Signature" => WebhookDispatcher.signature(revoker.secret, timestamp, body)
      }
      { headers:, body: }
    end

  end
end
