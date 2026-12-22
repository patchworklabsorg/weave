# frozen_string_literal: true

require "rails_helper"

RSpec.describe Saml::RequestValidator do
  let(:service_provider) { create(:saml_service_provider) }

  def check(params, binding: :redirect)
    described_class.call(params[:SAMLRequest], relay_state: params[:RelayState], deflated: binding == :redirect)
  end

  def refusal(params, binding: :redirect)
    check(params, binding:)
    nil
  rescue described_class::Refused => error
    error.key
  end

  def refusal_after(&edit) = refusal(saml_params(service_provider, edit:))

  %i[redirect post].each do |binding|
    it "reads a request from the #{binding} binding" do
      result = check(saml_params(service_provider, binding:, relay_state: "state-1"), binding:)

      expect(result).to have_attributes(saml_service_provider: service_provider, request_id: saml_request_id,
                                        relay_state: "state-1", force_authn: false, is_passive: false)
    end
  end

  it "reads ForceAuthn and IsPassive" do
    result = check(saml_params(service_provider, force_authn: true, passive: true))

    expect(result).to have_attributes(force_authn: true, is_passive: true)
  end

  it "accepts a request with no Destination, ACS URL or binding" do
    params = saml_params(service_provider, edit: ->(xml) { xml.gsub(/ (Destination|AssertionConsumerServiceURL)='[^']*'/, "") })

    expect(refusal(params)).to be_nil
  end

  it "refuses an issuer that Weave does not know, or that is disabled" do
    expect(refusal(saml_params(service_provider, sp_entity_id: "https://other.example.com"))).to eq(:unknown_issuer)

    service_provider.update!(enabled: false)
    expect(refusal(saml_params(service_provider))).to eq(:unknown_issuer)
  end

  it "refuses a different ACS URL, Destination or response binding" do
    expect(refusal(saml_params(service_provider, assertion_consumer_service_url: "https://evil.example.com/acs"))).to eq(:acs_mismatch)
    expect(refusal(saml_params(service_provider, idp_sso_service_url: "https://other.example.com/sso"))).to eq(:bad_destination)
    artifact = "urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact"
    expect(refusal(saml_params(service_provider, protocol_binding: artifact))).to eq(:bad_binding)
  end

  it "accepts a request from the last 5 minutes only" do
    params = saml_params(service_provider)

    travel_to(4.minutes.from_now) { expect(refusal(params)).to be_nil }
    travel_to(6.minutes.from_now) { expect(refusal(params)).to eq(:stale) }
    travel_to(2.minutes.ago) { expect(refusal(params)).to eq(:stale) }
  end

  it "refuses an empty, broken or unexpected value", :aggregate_failures do
    expect(refusal({})).to eq(:malformed)
    expect(refusal({ SAMLRequest: ["x"] })).to eq(:malformed)
    expect(refusal({ SAMLRequest: "not deflate" })).to eq(:malformed)
    expect(refusal({ SAMLRequest: encode_saml("<broken", :post) }, binding: :post)).to eq(:malformed)
    expect(refusal({ SAMLRequest: encode_saml("<Other/>", :post) }, binding: :post)).to eq(:malformed)
    expect(refusal_after { |xml| xml.sub(/ ID='[^']*'/, "") }).to eq(:malformed)
    expect(refusal_after { |xml| xml.sub(/ IssueInstant='[^']*'/, " IssueInstant='soon'") }).to eq(:malformed)
  end

  it "refuses a document type, so there is no entity to expand" do
    expect(refusal_after { |xml| xml.sub("<samlp:AuthnRequest", "<!DOCTYPE x [<!ENTITY a 'b'>]><samlp:AuthnRequest") }).to eq(:malformed)
  end

  it "refuses a value over 64 KB before it decodes it" do
    expect(Base64).not_to receive(:decode64)

    expect(refusal({ SAMLRequest: "A" * 65.kilobytes })).to eq(:request_too_large)
  end

  it "stops a small value that expands to a large document" do
    bomb = encode_saml(" " * 30.megabytes, :redirect)

    expect(bomb.bytesize).to be < described_class::MAX_ENCODED_BYTES
    expect(refusal({ SAMLRequest: bomb })).to eq(:request_too_large)
  end

  it "refuses a RelayState over 80 bytes, and does not cut it" do
    expect(refusal(saml_params(service_provider, relay_state: "r" * 80))).to be_nil
    expect(refusal(saml_params(service_provider, relay_state: "é" * 41))).to eq(:relay_state_too_long)
    expect(refusal(saml_params(service_provider).merge(RelayState: { a: "b" }))).to eq(:malformed)
  end

  it "has a text for every error" do
    keys = File.read(Rails.root.join("app/services/saml/request_validator.rb")).scan(/refuse\(:(\w+)\)/).flatten.uniq

    expect(keys.size).to be >= 8
    expect(keys.reject { |key| I18n.exists?("saml.errors.#{key}") }).to be_empty
  end
end
