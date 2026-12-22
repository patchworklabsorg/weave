# frozen_string_literal: true

# The SAML 2.0 side of an app that signs members in through SAML (a service
# provider, SP). The app itself is an oauth_applications row, so AppAccess,
# access grants, roles, access requests and the launcher work for it with no
# SAML code. Doorkeeper refuses every OAuth flow for such a row (see
# OauthApplicationSaml). Read docs/SAML.md.
#
# Weave sends a signed response with member data to `acs_url` and nowhere
# else, so only a superadmin may change these fields.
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
class SamlServiceProvider < ApplicationRecord
  has_paper_trail

  belongs_to :application, class_name: "Doorkeeper::Application", foreign_key: :oauth_application_id,
                           inverse_of: :saml_service_provider
  has_many :saml_requests, dependent: :delete_all
  has_many :saml_sign_ins, dependent: :delete_all

  normalizes :entity_id, :acs_url, with: ->(value) { value.strip }
  # The form sends an empty value with the checkboxes.
  normalizes :attribute_keys, with: ->(keys) { keys.compact_blank.uniq }

  validates :entity_id, presence: true, length: { maximum: 1024 }, uniqueness: true
  validates :acs_url, presence: true, length: { maximum: 2000 }
  validate :acs_url_is_a_secure_web_address, if: -> { acs_url.present? }
  validate :attribute_keys_are_known

  private

  def acs_url_is_a_secure_web_address
    uri = URI.parse(acs_url)
    schemes = Rails.env.development? ? %w[https http] : %w[https]
    return if schemes.include?(uri.scheme) && uri.host.present? && uri.userinfo.nil? && uri.fragment.nil?

    errors.add(:acs_url, "must be an https URL")
  rescue URI::InvalidURIError
    errors.add(:acs_url, "must be an https URL")
  end

  def attribute_keys_are_known
    unknown = attribute_keys - Saml::Attributes::ALL.keys
    errors.add(:attribute_keys, "has an unknown attribute: #{unknown.to_sentence}") if unknown.any?
  end

end
