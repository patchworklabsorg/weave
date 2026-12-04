# frozen_string_literal: true

# Tells the identity team when the digital ID checks of the month reach a
# threshold of the provider's free credit (see DigitalIdUsage). It runs after
# each started check. Each threshold alerts one time per month: the marker is
# in the cache, and a lost marker only repeats an alert.
class DigitalIdUsageJob < ApplicationJob
  queue_as :default

  retry_on Slack::Web::Api::Errors::TooManyRequestsError, attempts: 10,
                                                          wait: ->(executions) { [executions * 30, 300].min }
  retry_on Slack::Web::Api::Errors::ServerError, wait: :polynomially_longer, attempts: 5

  def perform
    threshold = DigitalIdUsage.threshold_reached
    return if threshold.nil?

    key = "digital_id_usage_alert:#{Time.current.utc.strftime('%Y-%m')}:#{threshold}"
    return if Rails.cache.exist?(key)

    text = message(threshold)
    Rails.logger.warn("DigitalIdUsageJob: #{text}")
    service = SlackService.new
    service.post_to_identity_channel(text) if service.configured? && service.identity_channel.present?
    Rails.cache.write(key, true, expires_in: 40.days)
  rescue Slack::Web::Api::Errors::SlackError => e
    Rails.logger.error("DigitalIdUsageJob: alert not posted: #{e.message}")
  end

  private

  def message(threshold)
    provider = DigitalIdProvider.current&.name || "The digital ID provider"
    I18n.t(DigitalIdUsage.blocked? ? "verification.slack.team.digital_id_usage_blocked" : "verification.slack.team.digital_id_usage",
           provider:, threshold:, checks: DigitalIdUsage.checks_this_month, free_checks: DigitalIdUsage.free_checks,
           cost: format("$%.2f", DigitalIdUsage.cost_cents / 100.0), credit: format("$%.2f", DigitalIdUsage.free_credit_cents / 100.0))
  end

end
