# frozen_string_literal: true

require "rails_helper"

RSpec.describe Saml::DeniedResponse do
  let(:saml_request) { create(:saml_request) }
  let(:service_provider) { saml_request.saml_service_provider }

  described_class::STATUSES.each do |status|
    it "is a signed #{status} answer with no assertion" do
      encoded = described_class.call(saml_request:, status:)
      xml = Base64.decode64(encoded)
      response = parse_saml_response(encoded, service_provider, request_id: saml_request.request_id)

      expect(signed_by_weave?(xml)).to be(true)
      expect(response).to have_attributes(success?: false, in_response_to: saml_request.request_id, destination: service_provider.acs_url)
      expect(response.is_valid?).to be(false)
      expect(xml).to include("#{SamlHelpers::STATUS}Responder", "#{SamlHelpers::STATUS}#{status}")
      expect(xml).not_to include("Assertion>")
    end
  end

  it "is not valid after a change" do
    xml = Base64.decode64(described_class.call(saml_request:, status: "RequestDenied"))

    expect(signed_by_weave?(xml.sub("RequestDenied", "NoPassive"))).to be(false)
  end

  it "refuses a status that Weave does not use" do
    expect { described_class.call(saml_request:, status: "Success") }.to raise_error(ArgumentError)
  end
end
