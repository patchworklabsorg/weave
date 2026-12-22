# frozen_string_literal: true

# A SAML service provider for specs, played by ruby-saml. That is a different
# library from the one that signs in Weave, so it checks the responses the way
# a real app does.
module SamlHelpers
  STATUS = "urn:oasis:names:tc:SAML:2.0:status:"

  # The ID of the last request from saml_params.
  attr_reader :saml_request_id

  def saml_settings(service_provider, **overrides)
    OneLogin::RubySaml::Settings.new.tap do |settings|
      settings.sp_entity_id = service_provider.entity_id
      settings.assertion_consumer_service_url = service_provider.acs_url
      settings.idp_entity_id = "http://www.example.com/saml/metadata"
      settings.idp_sso_service_url = "http://www.example.com/saml/sso"
      settings.idp_cert = SamlSigningKey.current.certificate.to_pem
      settings.security[:want_assertions_signed] = true
      overrides.each { |name, value| settings.public_send(:"#{name}=", value) }
    end
  end

  # The request parameters of an AuthnRequest, as the app would send them.
  # `edit` changes the XML first.
  def saml_params(service_provider, binding: :redirect, relay_state: nil, edit: nil, **overrides)
    request = OneLogin::RubySaml::Authrequest.new
    xml = request.create_authentication_xml_doc(saml_settings(service_provider, **overrides)).to_s
    @saml_request_id = request.uuid
    xml = edit.call(xml) if edit
    { SAMLRequest: encode_saml(xml, binding), RelayState: relay_state }.compact
  end

  def encode_saml(xml, binding)
    xml = Zlib::Deflate.new(Zlib::DEFAULT_COMPRESSION, -Zlib::MAX_WBITS).deflate(xml, Zlib::FINISH) if binding == :redirect
    Base64.strict_encode64(xml)
  end

  def parse_saml_response(encoded, service_provider, request_id:)
    OneLogin::RubySaml::Response.new(encoded, settings: saml_settings(service_provider), matches_request_id: request_id)
  end

  # True when the signature on the message itself is valid. For a refused
  # sign-in, which has no assertion and so is never valid as a sign-in.
  def signed_by_weave?(xml)
    XMLSecurity::SignedDocument.new(xml).validate_document_with_cert(SamlSigningKey.current.certificate, true)
  end
end

RSpec.configure { |config| config.include SamlHelpers }
