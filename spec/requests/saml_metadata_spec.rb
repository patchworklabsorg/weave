# frozen_string_literal: true

require "rails_helper"

RSpec.describe "SAML IdP metadata", type: :request do
  let(:settings) { OneLogin::RubySaml::IdpMetadataParser.new.parse_to_hash(response.body) }

  it "gives a service provider the entity ID, the endpoints and the certificate" do
    get saml_metadata_path

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/xml")
    expect(settings).to include(idp_entity_id: "http://www.example.com/saml/metadata",
                                idp_sso_service_url: "http://www.example.com/saml/sso",
                                name_identifier_format: "urn:oasis:names:tc:SAML:2.0:nameid-format:persistent")
    expect(response.body).to include("bindings:HTTP-POST", "bindings:HTTP-Redirect")
    expect(settings[:idp_cert]).to eq(Base64.strict_encode64(SamlSigningKey.current.certificate.to_der))
  end

  it "is public, cached and sets no cookie" do
    get saml_metadata_path

    expect(response.headers["Cache-Control"]).to include("public", "max-age=3600")
    expect(response.headers["Set-Cookie"]).to be_blank
  end

  it "lists both certificates during a rotation" do
    upcoming = SamlSigningKey.send(:test_pair)
    allow(SamlSigningKey).to receive(:next_pair).and_return(upcoming)

    get saml_metadata_path

    expected = [SamlSigningKey.current, upcoming].map { |pair| Base64.strict_encode64(pair.certificate.to_der) }
    expect(settings.dig(:idp_cert_multi, :signing)).to eq(expected)
  end

  it "answers 503 before a key is configured" do
    allow(SamlSigningKey).to receive(:current).and_raise(SamlSigningKey::MissingKey, "No SAML signing key configured.")

    get saml_metadata_path

    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Cache-Control"]).to include("no-store")
  end
end
