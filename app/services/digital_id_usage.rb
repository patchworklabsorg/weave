# frozen_string_literal: true

# How much of the provider's free monthly credit Weave used, so the team
# hears about it before the credit is gone (see config/kyc/verification.yml,
# digital_id).
#
# There are two sources:
#
# 1. The provider's balance (DigitalIdProvider::Base#balance), when the
#    provider gives one. This is the real number: the provider takes money
#    from it only for the parts of a check that finished. DigitalIdUsageJob
#    reads it and keeps it in the cache for BALANCE_TTL. Code in a request
#    reads the cache only, and never calls the provider.
# 2. Weave's own count, when there is no balance (no provider answer, or a
#    balance above the free credit because of a top-up). Each
#    digital_id_started event of the calendar month (UTC), and each ID check
#    that a guardian started in it (GuardianIdCheck), counts as one full
#    check at price_per_check_cents. This is the upper limit of the cost,
#    because a member who does not finish costs less or nothing.
#
# DigitalIdUsageJob sends one alert for each threshold in alert_at_percent,
# one time per month. The digital ID path closes, and members use the upload,
# in two cases: the balance can't pay for one more check and the provider
# does not top it up by itself (the provider refuses new checks then), or
# block_at_limit is set and the next check would go over the free credit.
# An admin can keep the path open with the OVERRIDE_FLAG flag in Flipper.
module DigitalIdUsage
  OVERRIDE_FLAG = :digital_id_open_without_credit
  BALANCE_KEY = "digital_id_usage:balance"
  BALANCE_TTL = 1.hour

  class << self
    def config = VerificationSettings.config.fetch(:digital_id)

    # An adult whose check is clean is verified with no call (see
    # VerificationFlow). So is a member under 18 whose guardian passed the
    # ID check (see GuardianIdCheck). Any other member under 18 has the call.
    def no_call_for?(user)
      return false if user.nil? || user.birthday.blank?
      return config.fetch(:no_call_for_adults) unless user.minor?

      config.fetch(:no_call_for_minors) && user.guardian_id_checked?
    end

    def free_credit_cents = config.fetch(:monthly_free_credit_cents)

    def price_cents = config.fetch(:price_per_check_cents)

    def thresholds = Array(config.fetch(:alert_at_percent)).map(&:to_i).sort

    def month(now = Time.current) = now.utc.all_month

    # The provider's balance from the cache: { cents:, auto_refill: }, or nil
    # when Weave does not know it.
    def balance
      value = Rails.cache.read(BALANCE_KEY)
      value if value.is_a?(Hash) && value[:cents].is_a?(Integer)
    end

    # Asks the provider for the balance and puts it in the cache. A provider
    # that has no balance or does not answer clears it, and Weave uses its
    # own count.
    def refresh_balance
      fresh = DigitalIdProvider.current&.balance
      if fresh
        Rails.cache.write(BALANCE_KEY, { cents: fresh.cents, auto_refill: fresh.auto_refill }, expires_in: BALANCE_TTL)
      else
        Rails.cache.delete(BALANCE_KEY)
      end
      balance
    rescue DigitalIdProvider::Error => e
      Rails.logger.warn("DigitalIdUsage: balance not read: #{e.message}")
      Rails.cache.delete(BALANCE_KEY)
      nil
    end

    # The balance, when it shows the use of the free credit. A balance above
    # the free credit has a top-up in it, and shows nothing about the month.
    def credit_left_cents
      cents = balance&.fetch(:cents)
      cents if cents && cents <= free_credit_cents
    end

    # True when the numbers are the provider's, false when they are Weave's
    # own count.
    def from_provider? = !credit_left_cents.nil?

    def checks_this_month(now = Time.current)
      # A guardian's checks count in the month of the last one.
      VerificationEvent.where(kind: "digital_id_started", created_at: month(now)).count +
        GuardianConsent.where(digital_id_started_at: month(now)).sum(:digital_id_checks)
    end

    def cost_cents(now = Time.current)
      left = credit_left_cents
      left ? free_credit_cents - [left, 0].max : checks_this_month(now) * price_cents
    end

    # Full checks that the free credit pays for in one month.
    def free_checks = price_cents.positive? ? free_credit_cents / price_cents : 0

    # Full checks that the credit still pays for.
    def checks_left(now = Time.current)
      return 0 unless price_cents.positive?

      [free_credit_cents - cost_cents(now), 0].max / price_cents
    end

    # The credit is used up for Weave when it can't pay for one more check.
    def percent_used(now = Time.current)
      return 0 if free_credit_cents <= 0
      return 100 if from_provider? && credit_left_cents < price_cents

      (cost_cents(now) * 100.0 / free_credit_cents).floor
    end

    # The highest threshold that the use of this month reached, or nil.
    def threshold_reached(now = Time.current)
      used = percent_used(now)
      thresholds.select { |threshold| used >= threshold }.max
    end

    # True when the provider would refuse a new check: the balance can't pay
    # for it, and the provider does not top the balance up by itself.
    def out_of_credit?
      known = balance
      !known.nil? && !known[:auto_refill] && known[:cents] < price_cents
    end

    # True when the credit closes the path, before an admin's override.
    def limit_reached?(now = Time.current)
      return true if out_of_credit?

      config.fetch(:block_at_limit) && cost_cents(now) + price_cents > free_credit_cents
    end

    # An admin keeps the path open in Flipper.
    def override? = Flipper.enabled?(OVERRIDE_FLAG)

    def blocked?(now = Time.current) = limit_reached?(now) && !override?

  end
end
