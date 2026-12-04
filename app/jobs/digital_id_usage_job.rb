# frozen_string_literal: true

# Tells the identity team when the digital ID checks of the month reach a
# threshold of the provider's free credit (see DigitalIdUsage). It runs after
# each started check, after each webhook of the provider and after a start
# that the provider refused. It reads the provider's balance first. Each
# threshold alerts one time per month: the marker is in the cache, and a lost
# marker only repeats an alert.
class DigitalIdUsageJob < ApplicationJob
  queue_as :default

  retry_on Slack::Web::Api::Errors::TooManyRequestsError, attempts: 10,
                                                          wait: ->(executions) { [executions * 30, 300].min }
  retry_on Slack::Web::Api::Errors::ServerError, wait: :polynomially_longer, attempts: 5

  def perform
    DigitalIdUsage.refresh_balance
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
    scope = "verification.slack.team"
    values = { provider:, threshold:, checks: DigitalIdUsage.checks_this_month, free_checks: DigitalIdUsage.free_checks,
               cost: dollars(DigitalIdUsage.cost_cents), credit: dollars(DigitalIdUsage.free_credit_cents)
}
    unless DigitalIdUsage.from_provider?
      return I18n.t(DigitalIdUsage.blocked? ? "digital_id_usage_blocked" : "digital_id_usage", scope:, **values)
    end

    I18n.t("digital_id_balance", scope:, **values, left: dollars(DigitalIdUsage.credit_left_cents),
                                 checks_left: DigitalIdUsage.checks_left, after: I18n.t("digital_id_balance_after.#{after}", scope:, provider:))
  end

  # What follows for the team: the path is closed, an admin keeps it open,
  # the provider charges a card, or the provider stops.
  def after
    return "closed" if DigitalIdUsage.blocked?
    return "kept_open" if DigitalIdUsage.limit_reached?

    DigitalIdUsage.balance[:auto_refill] ? "charges" : "stops"
  end

  def dollars(cents) = format("$%.2f", cents / 100.0)

end
