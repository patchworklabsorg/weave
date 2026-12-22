# frozen_string_literal: true

require "rails_helper"

RSpec.describe Saml::MetadataImport do
  def descriptor(acs: %(<AssertionConsumerService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="https://sp.example.com/acs" index="1"/>))
    %(<SPSSODescriptor protocolSupportEnumeration="urn:oasis:names:tc:SAML:2.0:protocol">#{acs}</SPSSODescriptor>)
  end

  def entity(content = descriptor, id: "https://sp.example.com")
    %(<EntityDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata" entityID="#{id}">#{content}</EntityDescriptor>)
  end

  def refusal_of(xml)
    described_class.call(xml)
    nil
  rescue described_class::Error => error
    error.message
  end

  it "reads the entity ID and the HTTP-POST ACS URL" do
    artifact = %(<AssertionConsumerService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-Artifact" Location="https://sp.example.com/artifact" index="0"/>)
    post = %(<AssertionConsumerService Binding="urn:oasis:names:tc:SAML:2.0:bindings:HTTP-POST" Location="https://sp.example.com/acs" index="1"/>)

    result = described_class.call(entity(descriptor(acs: artifact + post)))

    expect(result).to have_attributes(entity_id: "https://sp.example.com", acs_url: "https://sp.example.com/acs")
  end

  it "refuses blank and very large metadata" do
    expect(refusal_of("")).to include("Paste the metadata")
    expect(refusal_of("a" * (1.megabyte + 1))).to include("larger than 1 MB")
  end

  it "refuses metadata that it can't use" do
    several = %(<EntitiesDescriptor xmlns="urn:oasis:names:tc:SAML:2.0:metadata">#{entity}#{entity(id: 'https://other.example.com')}</EntitiesDescriptor>)

    expect(refusal_of("<EntityDescriptor>")).to include("can't read")
    expect(refusal_of(entity(""))).to include("no service provider")
    expect(refusal_of(several)).to include("more than one entity")
    expect(refusal_of(entity(descriptor + descriptor))).to include("more than one entity")
    expect(refusal_of(entity(descriptor(acs: "")))).to include("no ACS URL")
  end

  it "refuses a document type, so no entity can expand or read a file" do
    internal = %(<!DOCTYPE x [<!ENTITY a "https://evil.example.com">]>#{entity(id: '&a;')})
    external = %(<!DOCTYPE x [<!ENTITY a SYSTEM "file:///etc/hosts">]>#{entity(id: 'x')})
    remote = %(<!DOCTYPE x SYSTEM "https://evil.example.com/x.dtd">#{entity})

    expect([internal, external, remote].map { |xml| refusal_of(xml) }).to all(include("can't read"))
  end
end
