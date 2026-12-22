# frozen_string_literal: true

FactoryBot.define do
  # A member's own OAuth app (see DeveloperApps).
  factory :developer_app, class: "Doorkeeper::Application" do
    sequence(:name) { |n| "Kite #{n}" }
    redirect_uri { "https://kite.example.com/cb" }
    scopes { "openid profile" }
    trust_level { "third_party" }
    owner { association(:user, :verified, developer_mode: true) }
  end

  factory :developer_app_collaborator do
    application { association(:developer_app) }
    invited_by { application.owner }
    sequence(:email) { |n| "invited#{n}@example.com" }
    invited_at { 2.hours.ago }

    trait :accepted do
      user { association(:user, :verified, developer_mode: true) }
      email { user.email }
      status { "accepted" }
      accepted_at { 1.hour.ago }
    end
  end
end
