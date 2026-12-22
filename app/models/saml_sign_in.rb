# frozen_string_literal: true

# The SAML sign-in log: one row for each answer that Weave sent for a signed-in
# member. `reason` is the AppAccess decision, or what a passive request lacks. It holds no IP address.
# DataRetention::Sweeps deletes old rows.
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
class SamlSignIn < ApplicationRecord
  belongs_to :user
  belongs_to :saml_service_provider

  # unsupported: the service provider asked for a new sign-in (ForceAuthn).
  enum :result, { success: "success", refused: "refused", unsupported: "unsupported" }, validate: true

end
