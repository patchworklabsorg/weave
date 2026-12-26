# frozen_string_literal: true

FactoryBot.define do
  # A SAML app: `create(:saml_service_provider).application` is its
  # oauth_applications row. Open to everyone, so a spec restricts it itself.
  factory :saml_service_provider do
    transient do
      name { "Payroll" }
      app_attributes { {} }
    end

    application { association(:saml_application, strategy: :build, name:, saml_service_provider: instance, **app_attributes) }
    sequence(:entity_id) { |n| "https://sp#{n}.example.com/saml/metadata" }
    sequence(:acs_url) { |n| "https://sp#{n}.example.com/saml/acs" }
    attribute_keys { [] }
    enabled { true }
  end

  # Use the :saml_service_provider factory. The row alone is not valid.
  factory :saml_application, class: "Doorkeeper::Application" do
    name { "Payroll" }
    confidential { true }
  end
end
