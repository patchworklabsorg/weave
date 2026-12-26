# frozen_string_literal: true

FactoryBot.define do
  factory :guardian_consent do
    user factory: %i[user verified minor]
    guardian_name { "Grace Hopper" }
    sequence(:guardian_email) { |n| "guardian#{n}@example.org" }
    # Mirrors GuardianConsent.issue!, but keeps the raw token reachable from
    # the spec.
    transient do
      raw_token { SecureRandom.urlsafe_base64(32) }
    end

    token_digest { GuardianConsent.digest_for(raw_token) }
    sent_at { Time.current }
    expires_at { GuardianConsent::LINK_LIFETIME.from_now }

    trait :granted do
      status { "granted" }
      signed_name { "Grace Hopper" }
      granted_at { 1.day.ago }
      text_version { GuardianConsent::TEXT_VERSION }
    end
  end
end
