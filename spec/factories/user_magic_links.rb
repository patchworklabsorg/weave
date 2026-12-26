# frozen_string_literal: true

FactoryBot.define do
  factory :user_magic_link, class: "User::MagicLink" do
    user
    # Mirrors User::MagicLink.issue!, but keeps the raw token reachable from the
    # spec via the transient attribute.
    transient do
      token { SecureRandom.urlsafe_base64(32) }
    end

    token_digest { User::MagicLink.digest_for(token) }
    expires_at { User::MagicLink::EXPIRATION.from_now }
    used_at { nil }

    after(:build) { |link, evaluator| link.token = evaluator.token }

    trait :used do
      used_at { 1.minute.ago }
    end

    trait :expired do
      expires_at { 1.minute.ago }
    end
  end
end
