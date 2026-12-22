# frozen_string_literal: true

require "rails_helper"

RSpec.describe SamlSigningKey do
  # Memoized for the process, so each example starts clean and restores it.
  around do |example|
    names = %i[@current @next_pair]
    saved = names.filter_map { |name| [name, described_class.instance_variable_get(name)] if described_class.instance_variable_defined?(name) }
    forget = -> { names.each { |name| described_class.remove_instance_variable(name) if described_class.instance_variable_defined?(name) } }
    forget.call
    example.run
    forget.call
    saved.each { |name, value| described_class.instance_variable_set(name, value) }
  end

  def make_pair = described_class.send(:test_pair)

  def stub_credentials(**values)
    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig).with(:saml, anything) { |_, name| values[name] }
  end

  def pem(pair, prefix = "") = { "#{prefix}signing_key": pair.key.to_pem, "#{prefix}certificate": pair.certificate.to_pem }

  it "reads the pair from credentials" do
    pair = make_pair
    stub_credentials(**pem(pair))

    expect(described_class.current.key.to_pem).to eq(pair.key.to_pem)
    expect(described_class.published_certificates.map(&:to_pem)).to eq([pair.certificate.to_pem])
  end

  it "publishes the next certificate and signs with the current key" do
    pair = make_pair
    upcoming = make_pair
    stub_credentials(**pem(pair), **pem(upcoming, "next_"))

    expect(described_class.current.certificate.to_pem).to eq(pair.certificate.to_pem)
    expect(described_class.published_certificates.map(&:to_pem)).to eq([pair, upcoming].map { |each| each.certificate.to_pem })
  end

  it "refuses a certificate that is not the certificate of the key" do
    stub_credentials(**pem(make_pair), certificate: make_pair.certificate.to_pem)
    expect { described_class.current }.to raise_error(described_class::Mismatch, /saml\.certificate/)

    stub_credentials(**pem(make_pair, "next_"), next_certificate: make_pair.certificate.to_pem)
    expect { described_class.next_pair }.to raise_error(described_class::Mismatch, /saml\.next_certificate/)
  end

  it "refuses half a pair" do
    stub_credentials(signing_key: make_pair.key.to_pem, certificate: " ")

    expect { described_class.current }.to raise_error(described_class::Mismatch, /both/)

    stub_credentials(**pem(make_pair), next_certificate: make_pair.certificate.to_pem)
    expect { described_class.published_certificates }.to raise_error(described_class::Mismatch, /both saml\.next_signing_key/)
  end

  it "never signs with a key of its own outside test" do
    stub_credentials
    allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new("production"))

    expect { described_class.current }.to raise_error(described_class::MissingKey, /No SAML signing key/)
  end
end
