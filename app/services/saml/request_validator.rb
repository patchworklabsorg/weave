# frozen_string_literal: true

module Saml
  # Decodes and checks an AuthnRequest. The endpoint is public, so the sizes are
  # limited before any work. The checks do not include a signature: Weave
  # answers only to the ACS URL it stores, never to one from the request.
  #
  # The gem's SamlIdp::Request is not used, because it inflates with no limit.
  class RequestValidator
    # `key` names the text in saml.errors.
    class Refused < StandardError
      attr_reader :key

      def initialize(key)
        @key = key
        super("SAML request refused: #{key}")
      end

    end

    Result = Data.define(:saml_service_provider, :request_id, :relay_state, :force_authn, :is_passive)

    MAX_ENCODED_BYTES = 64.kilobytes
    MAX_XML_BYTES = 256.kilobytes
    MAX_AGE = 5.minutes
    MAX_CLOCK_SKEW = 1.minute
    # The limit in the SAML bindings specification.
    MAX_RELAY_STATE_BYTES = 80
    MAX_ID_BYTES = 255
    NAMESPACES = { "samlp" => XML::Namespaces::PROTOCOL, "saml" => XML::Namespaces::ASSERTION }.freeze
    POST_BINDING = "urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST"

    # deflated: true for the HTTP-Redirect binding.
    def self.call(encoded, relay_state:, deflated:) = new(encoded, relay_state:, deflated:).call

    def initialize(encoded, relay_state:, deflated:)
      @encoded = encoded
      @relay_state = relay_state.presence
      @deflated = deflated
    end

    def call
      check_parameters
      @request = parse
      service_provider = SamlServiceProvider.find_by(entity_id: issuer, enabled: true) || refuse(:unknown_issuer)
      check_request(service_provider)

      Result.new(saml_service_provider: service_provider, request_id: @request["ID"], relay_state: @relay_state,
                 force_authn: flag("ForceAuthn"), is_passive: flag("IsPassive"))
    end

    private

    def refuse(key) = raise(Refused, key)

    def check_parameters
      refuse(:malformed) unless @encoded.is_a?(String) && @encoded.present?
      refuse(:request_too_large) if @encoded.bytesize > MAX_ENCODED_BYTES
      return if @relay_state.nil?

      refuse(:malformed) unless @relay_state.is_a?(String) && @relay_state.exclude?("\0")
      refuse(:relay_state_too_long) if @relay_state.bytesize > MAX_RELAY_STATE_BYTES
    end

    def parse
      decoded = Base64.decode64(@encoded)
      document = StrictXml.parse(@deflated ? inflate(decoded) : decoded)
      document&.at_xpath("/samlp:AuthnRequest", NAMESPACES) || refuse(:malformed)
    end

    # Stops as soon as the output passes the limit, so a small value can't
    # expand to gigabytes.
    def inflate(data)
      output = +""
      inflater = Zlib::Inflate.new(-Zlib::MAX_WBITS)
      inflater.inflate(data) do |chunk|
        output << chunk
        refuse(:request_too_large) if output.bytesize > MAX_XML_BYTES
      end
      output
    rescue Zlib::Error
      refuse(:malformed)
    ensure
      inflater&.close
    end

    def issuer = @request.at_xpath("saml:Issuer", NAMESPACES)&.text.to_s.strip

    def check_request(service_provider)
      refuse(:malformed) unless @request["ID"].present? && @request["ID"].bytesize <= MAX_ID_BYTES
      # An unsigned request often has no Destination.
      refuse(:bad_destination) if differs?("Destination", SamlIdp.config.single_service_post_location)
      refuse(:stale) unless issued_at.between?(MAX_AGE.ago, MAX_CLOCK_SKEW.from_now)
      refuse(:acs_mismatch) if differs?("AssertionConsumerServiceURL", service_provider.acs_url)
      refuse(:bad_binding) if differs?("ProtocolBinding", POST_BINDING)
    end

    def differs?(attribute, expected) = @request[attribute].present? && @request[attribute] != expected

    def issued_at
      Time.iso8601(@request["IssueInstant"].to_s)
    rescue ArgumentError
      refuse(:malformed)
    end

    def flag(attribute) = %w[true 1].include?(@request[attribute])

  end
end
