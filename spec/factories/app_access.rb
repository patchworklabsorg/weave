# frozen_string_literal: true

FactoryBot.define do
  factory :oauth_application, class: "Doorkeeper::Application" do
    sequence(:name) { |n| "App #{n}" }
    redirect_uri { "https://client.example.com/cb" }
  end

  factory :application_access_grant do
    application factory: :oauth_application
    grantee factory: :group
  end

  factory :application_role do
    application factory: :oauth_application
    sequence(:key) { |n| "role-#{n}" }
    name { "Reviewer" }
  end

  factory :application_role_assignment do
    role factory: :application_role
    assignee factory: :group
  end

  factory :group_grant do
    group
    grantee factory: :user
    permission { "manage_members" }
  end
end
