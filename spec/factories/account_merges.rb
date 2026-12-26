# frozen_string_literal: true

FactoryBot.define do
  factory :account_merge do
    survivor factory: %i[user verified]
    merged_user factory: %i[user verified]
    requested_by factory: %i[user superadmin verified]
    reason { "Same person: confirmed on a call." }

    trait :confirmed do
      survivor_confirmed_at { 1.hour.ago }
      merged_confirmed_at { 1.hour.ago }
    end
  end
end
