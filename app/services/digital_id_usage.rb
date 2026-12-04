# frozen_string_literal: true

# How much of the provider's free monthly credit Weave used, so the team
# hears about it before the provider charges (see config/kyc/verification.yml,
# digital_id).
#
# Weave counts its own sessions: each digital_id_started event of the
# calendar month (UTC), and each ID check that a guardian started in it
# (GuardianIdCheck), counts as one full check at price_per_check_cents.
# This is the upper limit of the cost, because a member who does not finish
# can cost less. The provider's console has the real numbers.
#
# DigitalIdUsageJob sends one alert for each threshold in alert_at_percent,
# one time per month. With block_at_limit, the digital ID path closes when
# the next check would go over the free credit, and members use the upload.
module DigitalIdUsage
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

    def checks_this_month(now = Time.current)
      # A guardian's checks count in the month of the last one.
      VerificationEvent.where(kind: "digital_id_started", created_at: month(now)).count +
        GuardianConsent.where(digital_id_started_at: month(now)).sum(:digital_id_checks)
    end

    def cost_cents(now = Time.current) = checks_this_month(now) * price_cents

    # Full checks that the free credit pays for in one month.
    def free_checks = price_cents.positive? ? free_credit_cents / price_cents : 0

    def percent_used(now = Time.current)
      return 0 if free_credit_cents <= 0

      (cost_cents(now) * 100.0 / free_credit_cents).floor
    end

    # The highest threshold that the use of this month reached, or nil.
    def threshold_reached(now = Time.current)
      used = percent_used(now)
      thresholds.select { |threshold| used >= threshold }.max
    end

    # True when one more check would cost money and block_at_limit is set.
    def blocked?(now = Time.current)
      config.fetch(:block_at_limit) && cost_cents(now) + price_cents > free_credit_cents
    end

  end
end
