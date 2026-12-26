# frozen_string_literal: true

FactoryBot.define do
  # A Thread Count ledger entry (see ThreadCount::Entry). Defaults to a staff
  # vouch typed in by its author.
  factory :thread_count_entry, class: "ThreadCount::Entry" do
    user factory: %i[user verified]
    kind { "staff_vouch" }
    level { "staff" }
    author factory: %i[user admin verified]
    recorded_by { author }
    reason { "Ran the hack night with them and saw their work." }

    trait :moderation_case do
      kind { "moderation_case" }
      level { "minor" }
    end

    trait :external_signal do
      kind { "external_signal" }
      level { "github_student" }
    end
  end
end
