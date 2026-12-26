# frozen_string_literal: true

FactoryBot.define do
  factory :saml_sign_in do
    user
    saml_service_provider
    sequence(:request_id) { |n| "_request-#{n}" }
    result { "success" }
    reason { "open" }
  end
end
