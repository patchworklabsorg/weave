# frozen_string_literal: true

# == Schema Information
#
# Table name: saml_service_providers
# Database name: primary
#
#  id                   :bigint           not null, primary key
#  acs_url              :string           not null
#  attribute_keys       :string           default([]), not null, is an Array
#  enabled              :boolean          default(TRUE), not null
#  created_at           :datetime         not null
#  updated_at           :datetime         not null
#  entity_id            :string           not null
#  oauth_application_id :bigint           not null
#
# Indexes
#
#  index_saml_service_providers_on_entity_id             (entity_id) UNIQUE
#  index_saml_service_providers_on_oauth_application_id  (oauth_application_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (oauth_application_id => oauth_applications.id) ON DELETE => cascade
#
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
