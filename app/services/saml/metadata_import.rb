# frozen_string_literal: true

module Saml
  # Reads the entity ID and the ACS URL from the metadata XML of a service
  # provider. It saves nothing and makes no network request: a superadmin checks
  # the values in the form first.
  module MetadataImport
    # The message is ready to show.
    class Error < StandardError; end

    Result = Data.define(:entity_id, :acs_url)

    MAX_BYTES = 1.megabyte
    METADATA = "urn:oasis:names:tc:SAML:2.0:metadata"
    HTTP_POST = "urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST"

    class << self
      def call(xml)
        fail_with(:blank) if xml.blank?
        fail_with(:too_large) if xml.bytesize > MAX_BYTES

        document = StrictXml.parse(xml) || fail_with(:not_xml)

        entities = document.xpath("//md:EntityDescriptor", md: METADATA)
        descriptors = document.xpath("//md:EntityDescriptor/md:SPSSODescriptor", md: METADATA)
        fail_with(:no_service_provider) if descriptors.empty?
        fail_with(:several_service_providers) if entities.many? || descriptors.many?

        acs = descriptors.first.xpath("md:AssertionConsumerService", md: METADATA).find { |node| node["Binding"] == HTTP_POST }
        fail_with(:no_post_binding) if acs.nil?

        Result.new(entity_id: entities.first["entityID"].to_s, acs_url: acs["Location"].to_s)
      end

      private

      def fail_with(key)
        raise Error, I18n.t(key, scope: "saml.metadata_import")
      end

    end
  end
end
