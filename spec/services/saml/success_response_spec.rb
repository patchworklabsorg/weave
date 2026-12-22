# frozen_string_literal: true

require "rails_helper"

RSpec.describe Saml::SuccessResponse do
  let(:user) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace", email: "ada@example.com") }
  let(:service_provider) { create(:saml_service_provider, attribute_keys: %w[email given_name]) }
  let(:saml_request) { create(:saml_request, saml_service_provider: service_provider) }

  def build = described_class.call(user:, saml_request:)

  def parse(encoded) = parse_saml_response(encoded, service_provider, request_id: saml_request.request_id)

  it "is a response that a service provider accepts" do
    response = parse(build)

    expect(response.is_valid?).to be(true), response.errors.to_sentence
    expect(response).to have_attributes(nameid: user.p_id, name_id_format: "urn:oasis:names:tc:SAML:2.0:nameid-format:persistent",
                                        audiences: [service_provider.entity_id], in_response_to: saml_request.request_id,
                                        issuers: ["http://www.example.com/saml/metadata"])
    expect(response.not_on_or_after).to be_within(5.seconds).of(5.minutes.from_now)
  end

  it "holds the selected attributes and no others" do
    expect(parse(build).attributes.to_h).to eq("urn:oid:0.9.2342.19200300.100.1.3" => ["ada@example.com"], "urn:oid:2.5.4.42" => ["Ada"])
  end

  it "sends a list as one value for each item" do
    %w[team-0 team-1].each do |slug|
      group = create(:group, name: slug, slug:)
      create(:group_membership, user:, group:)
      ApplicationAccessGrant.create!(application: service_provider.application, grantee: group)
    end
    service_provider.update!(attribute_keys: %w[groups])

    expect(parse(build).attributes.multi("urn:patchworklabs:weave:attribute:groups")).to match_array(%w[team-0 team-1])
  end

  it "escapes a value with XML in it" do
    user.update!(first_name: "</saml:AttributeValue><x>&")

    response = parse(build)
    expect(response.is_valid?).to be(true), response.errors.to_sentence
    expect(response.attributes["urn:oid:2.5.4.42"]).to eq("</saml:AttributeValue><x>&")
  end

  it "signs the response and the assertion, each over its own element" do
    document = Nokogiri::XML(Base64.decode64(build))
    references = document.xpath("//ds:Reference/@URI", ds: "http://www.w3.org/2000/09/xmldsig#").map(&:value)
    assertions = document.xpath("//saml:Assertion", saml: "urn:oasis:names:tc:SAML:2.0:assertion")

    expect(references).to contain_exactly("##{document.root['ID']}", "##{assertions.sole['ID']}")
    expect(document.to_s).to include("rsa-sha256")
    expect(document.to_s).not_to include("rsa-sha1")
  end

  it "is not valid after a change to the member" do
    changed = Base64.decode64(build).sub(user.p_id, "PWL0AAAAAAAAA")

    expect(parse(Base64.strict_encode64(changed)).is_valid?).to be(false)
  end

  it "is not valid with a second, unsigned assertion in front (signature wrapping)" do
    document = Nokogiri::XML(Base64.decode64(build))
    assertion = document.at_xpath("//saml:Assertion", saml: "urn:oasis:names:tc:SAML:2.0:assertion")
    forged = assertion.dup
    forged["ID"] = "_forged"
    forged.at_xpath(".//saml:NameID", saml: "urn:oasis:names:tc:SAML:2.0:assertion").content = "PWL0AAAAAAAAA"
    assertion.add_previous_sibling(forged)

    expect(parse(Base64.strict_encode64(document.to_s)).is_valid?).to be(false)
  end

  # The gem reads the clock more than once while it signs.
  it "is valid when the second changes while Weave signs" do
    ticks = 0
    allow(Time).to(receive(:now).and_wrap_original { |original, *args| original.call(*args) + ((ticks += 1) * 0.4) })
    encoded = build
    RSpec::Mocks.space.proxy_for(Time).reset

    expect(ticks).to be > 2
    response = parse(encoded)
    response.options[:allowed_clock_drift] = 1.hour.to_i # Everything that reads the clock moves it on
    expect(response.is_valid?).to be(true), response.errors.to_sentence
  end
end
