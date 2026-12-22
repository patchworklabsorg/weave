# frozen_string_literal: true

# == Schema Information
#
# Table name: saml_sign_ins
# Database name: primary
#
#  id                       :bigint           not null, primary key
#  reason                   :string
#  result                   :string           not null
#  created_at               :datetime         not null
#  request_id               :string           not null
#  saml_service_provider_id :bigint           not null
#  user_id                  :bigint           not null
#
# Indexes
#
#  index_saml_sign_ins_on_created_at                               (created_at)
#  index_saml_sign_ins_on_saml_service_provider_id_and_created_at  (saml_service_provider_id,created_at)
#  index_saml_sign_ins_on_user_id_and_created_at                   (user_id,created_at)
#
# Foreign Keys
#
#  fk_rails_...  (saml_service_provider_id => saml_service_providers.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
FactoryBot.define do
  factory :saml_sign_in do
    user
    saml_service_provider
    sequence(:request_id) { |n| "_request-#{n}" }
    result { "success" }
    reason { "open" }
  end
end
