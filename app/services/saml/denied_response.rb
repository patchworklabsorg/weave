# frozen_string_literal: true

module Saml
  # A signed response without an assertion, for a sign-in that Weave refuses.
  # The gem builds only successful responses, so Weave writes the XML and the
  # gem signs it.
  class DeniedResponse
    include SamlIdp::Algorithmable
    include SamlIdp::Signable

    STATUSES = %w[RequestDenied NoPassive RequestUnsupported].freeze
    STATUS_PREFIX = "urn:oasis:names:tc:SAML:2.0:status:"

    # The Base64 value of the SAMLResponse field.
    def self.call(saml_request:, status:) = Base64.strict_encode64(new(saml_request:, status:).signed)

    def initialize(saml_request:, status:)
      raise ArgumentError, "unknown SAML status #{status.inspect}" unless STATUSES.include?(status)

      @saml_request = saml_request
      @status = status
      # Fixed here: signing builds the XML twice, and both must be the same.
      @issue_instant = Time.now.utc.iso8601
      self.reference_id = SecureRandom.uuid
    end

    def raw
      builder = Builder::XmlMarkup.new
      builder.tag! "samlp:Response", response_attributes do |response|
        response.Issuer SamlIdp.config.entity_id, xmlns: XML::Namespaces::ASSERTION
        sign response
        response.tag! "samlp:Status" do |outer|
          outer.tag! "samlp:StatusCode", Value: "#{STATUS_PREFIX}Responder" do |code|
            code.tag! "samlp:StatusCode", Value: "#{STATUS_PREFIX}#{@status}"
          end
        end
      end
    end

    private

    # nil: the algorithm in SamlIdp.config.
    def raw_algorithm = nil

    def response_attributes
      {
        ID: "_#{reference_id}", Version: "2.0", IssueInstant: @issue_instant,
        Destination: @saml_request.saml_service_provider.acs_url, InResponseTo: @saml_request.request_id,
        "xmlns:samlp" => XML::Namespaces::PROTOCOL
      }
    end

  end
end
