# frozen_string_literal: true

FactoryBot.define do
  factory :saml_request do
    saml_service_provider
    sequence(:request_id) { |n| "_request-#{n}" }
  end
end
