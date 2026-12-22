# frozen_string_literal: true

FactoryBot.define do
  factory :guardian_contact do
    user factory: %i[user verified minor]
    name { "Grace Hopper" }
    sequence(:email) { |n| "parent#{n}@example.org" }

    trait :confirmed do
      confirmed_at { 1.day.ago }
    end

    trait :wants_reports do
      confirmed
      monthly_reports { true }
      reports_chosen_at { 1.day.ago }
    end
  end
end
