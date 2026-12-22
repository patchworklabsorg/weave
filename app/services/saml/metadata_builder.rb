# frozen_string_literal: true

module Saml
  # Weave's IdP metadata. The gem's builder writes one certificate, and an
  # AttributeAuthorityDescriptor for a service that Weave does not have. This one
  # writes the sign-on part only, with every certificate of a rotation.
  class MetadataBuilder < SamlIdp::MetadataBuilder
    def raw
      builder = Builder::XmlMarkup.new
      builder.EntityDescriptor xmlns: Saml::XML::Namespaces::METADATA, entityID: entity_id do |entity|
        entity.IDPSSODescriptor protocolSupportEnumeration: protocol_enumeration, WantAuthnRequestsSigned: false do |descriptor|
          build_key_descriptors descriptor
          build_name_id_formats descriptor
          build_endpoint descriptor, [
            { tag: "SingleSignOnService", url: single_service_post_location, bind: "HTTP-POST" },
            { tag: "SingleSignOnService", url: single_service_redirect_location, bind: "HTTP-Redirect" }
          ]
        end
      end
    end

    private

    def build_key_descriptors(descriptor)
      SamlSigningKey.published_certificates.each do |certificate|
        descriptor.KeyDescriptor use: "signing" do |key_descriptor|
          key_descriptor.KeyInfo xmlns: Saml::XML::Namespaces::SIGNATURE do |key_info|
            key_info.X509Data { |x509| x509.X509Certificate Base64.strict_encode64(certificate.to_der) }
          end
        end
      end
    end

  end
end
