# frozen_string_literal: true

# Marks an OAuth application row as a SAML service provider (see
# SamlServiceProvider). Included into Doorkeeper::Application by
# config/initializers/oauth_application_public_id.rb.
#
# A SAML row has no redirect URI and no scopes, and no OAuth flow works for it
# (config/initializers/doorkeeper.rb, Oauth::TokensController).
module OauthApplicationSaml
  extend ActiveSupport::Concern

  included do
    has_one :saml_service_provider, foreign_key: :oauth_application_id, inverse_of: :application, dependent: :destroy
    # update_only: the nested form changes the row that exists and never
    # replaces it.
    accepts_nested_attributes_for :saml_service_provider, update_only: true

    validate :no_oauth_fields_on_a_saml_row, if: :saml?

    scope :saml, -> { where.associated(:saml_service_provider) }
    scope :without_saml, -> { where.missing(:saml_service_provider) }
  end

  # True on an unsaved row too, once its service provider is built.
  def saml? = saml_service_provider.present?

  private

  def no_oauth_fields_on_a_saml_row
    errors.add(:redirect_uri, "must be blank for a SAML app") if redirect_uri.present?
    errors.add(:scopes, "must be blank for a SAML app") if scopes.to_s.present?
  end

end
