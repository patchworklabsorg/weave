# frozen_string_literal: true

FactoryBot.define do
  factory :group do
    sequence(:name) { |n| "Group #{n}" }
    kind { "manual" }
    # Most specs link the group to an app, which needs an access group.
    purpose { "access" }

    trait :team do
      purpose { "team" }
    end

    trait :system do
      kind { "system" }
    end
  end

  factory :group_membership, class: "Group::Membership" do
    group
    user
    source { "manual" }
  end
end
