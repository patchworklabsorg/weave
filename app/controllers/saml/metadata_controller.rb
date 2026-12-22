# frozen_string_literal: true

module Saml
  # Weave's IdP metadata, which each service provider reads or stores. Public,
  # and not behind the saml_idp flag: it holds only certificates and URLs.
  class MetadataController < ActionController::API
    # The response is cached for everyone, so it must set no cookie.
    skip_before_action :track_ahoy_visit

    def show
      # Built first: without a key, the error must not get the cache header.
      metadata = MetadataBuilder.new.raw
      expires_in 1.hour, public: true
      render xml: metadata
    rescue SamlSigningKey::MissingKey => error
      Rails.logger.warn(error.message)
      response.headers["Cache-Control"] = "no-store"
      head :service_unavailable
    end

  end
end
