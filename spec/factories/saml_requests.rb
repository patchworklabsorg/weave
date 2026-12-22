# frozen_string_literal: true

# == Schema Information
#
# Table name: saml_requests
# Database name: primary
#
#  id                       :bigint           not null, primary key
#  expires_at               :datetime         not null
#  force_authn              :boolean          default(FALSE), not null
#  handle                   :string           not null
#  is_passive               :boolean          default(FALSE), not null
#  relay_state              :string
#  created_at               :datetime         not null
#  request_id               :string           not null
#  saml_service_provider_id :bigint           not null
#
# Indexes
#
#  index_saml_requests_on_expires_at                (expires_at)
#  index_saml_requests_on_handle                    (handle) UNIQUE
#  index_saml_requests_on_saml_service_provider_id  (saml_service_provider_id)
#
# Foreign Keys
#
#  fk_rails_...  (saml_service_provider_id => saml_service_providers.id) ON DELETE => cascade
#
FactoryBot.define do
  factory :saml_request do
    saml_service_provider
    sequence(:request_id) { |n| "_request-#{n}" }
  end
end
