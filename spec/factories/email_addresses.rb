# frozen_string_literal: true

FactoryBot.define do
  factory :email_address do
    user
    sequence(:email) { |n| "extra#{n}@example.com" }
    is_primary { false }

    trait :confirmed do
      confirmed_at { Time.current }
    end

    trait :with_confirmation_token do
      confirmation_token { SecureRandom.urlsafe_base64(32) }
      confirmation_sent_at { Time.current }
    end
  end
end
