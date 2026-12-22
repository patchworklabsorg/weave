# frozen_string_literal: true

FactoryBot.define do
  # A sign-in to an open app that the user may use.
  factory :app_sign_in do
    user factory: %i[user verified accepted_code_of_conduct]
    application { Doorkeeper::Application.create!(name: "Wiki", redirect_uri: "https://wiki.example.com/cb") }
    subject { user.p_id }
    first_signed_in_at { 1.day.ago }
    last_signed_in_at { 1.day.ago }
  end

  factory :application_revoker do
    application { Doorkeeper::Application.create!(name: "Wiki", redirect_uri: "https://wiki.example.com/cb") }
    adapter { "webhook" }
    url { "https://wiki.example.com/revoke" }
  end
end
