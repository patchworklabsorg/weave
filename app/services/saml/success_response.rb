# frozen_string_literal: true

module Saml
  # The signed response that signs a member in to a service provider: the Weave
  # ID as the NameID, and the attributes that a superadmin selected. The
  # response and the assertion are both signed.
  module SuccessResponse
    EXPIRES_IN = 5.minutes
    AUTHN_CONTEXT = "urn:oasis:names:tc:SAML:2.0:ac:classes:unspecified"

    # The gem reads the clock again while it signs. When the second changes in
    # between, the digest is of a different IssueInstant and the signature is
    # not valid. One time for each response prevents that.
    class Envelope < SamlIdp::ResponseBuilder
      private

      def now_iso = @now_iso ||= super

    end

    # The Base64 value of the SAMLResponse field.
    def self.call(user:, saml_request:)
      service_provider = saml_request.saml_service_provider
      attributes = Attributes.for(user, service_provider.application).to_h do |key, name, values|
        [key, { name:, getter: ->(_user) { values } }]
      end

      assertion = SamlIdp::AssertionBuilder.new(
        SecureRandom.uuid, SamlIdp.config.entity_id, user, service_provider.entity_id, saml_request.request_id,
        service_provider.acs_url, SamlIdp.config.algorithm, AUTHN_CONTEXT, EXPIRES_IN.to_i, nil, 0, nil, attributes
      ).signed

      Envelope.new(SecureRandom.uuid, SamlIdp.config.entity_id, service_provider.acs_url, saml_request.request_id,
                   assertion, SamlIdp.config.algorithm).encoded(signed_message: true)
    end

  end
end
