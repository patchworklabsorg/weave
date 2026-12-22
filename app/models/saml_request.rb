# frozen_string_literal: true

# A checked SAML AuthnRequest that waits for its answer (see
# Saml::SsoController). The service provider's cross-site POST carries no Weave
# session cookie, so Weave stores the request and continues it on a same-site
# page, which finds it by `handle`.
#
# Each request gets one answer: the answer deletes the row.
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
class SamlRequest < ApplicationRecord
  # Longer than the slowest sign-in: a magic link, then the second factor.
  KEEP = User::MagicLink::EXPIRATION + LoginAttempt::EXPIRATION + 5.minutes

  belongs_to :saml_service_provider
  has_secure_token :handle, length: 32

  before_validation(on: :create) { self.expires_at ||= KEEP.from_now }

  scope :live, -> { where(expires_at: Time.current..) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  # True for the one caller that deleted the row, so two tabs that continue
  # the same request can't both answer it.
  def consume! = self.class.live.where(id:).delete_all == 1

end
