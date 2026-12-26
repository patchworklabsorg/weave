# frozen_string_literal: true

require "rails_helper"

RSpec.describe Address, type: :model do
  it "requires city, state, and country" do
    address = described_class.new

    expect(address).not_to be_valid
    expect(address.errors[:city]).to be_present
    expect(address.errors[:state]).to be_present
    expect(address.errors[:country]).to be_present
  end

  describe "encryption at rest" do
    let(:address) do
      create(:shipping_address, line1: "1 Main St", postal_code: "05401", contact_name: "Ada",
                                contact_phone_number: "+18025550100", latitude: 44.47, longitude: -73.21)
    end

    def row = ActiveRecord::Base.connection.select_one("SELECT * FROM addresses WHERE id = #{address.id}")

    it "writes the street, contact and coordinates only as ciphertext" do
      expect(row).to include("line1" => nil, "postal_code" => nil, "contact_name" => nil, "contact_phone_number" => nil,
                             "latitude" => nil, "longitude" => nil)
      expect(row["line1_ciphertext"]).to be_present
      expect(row["line1_ciphertext"]).not_to include("Main")
    end

    it "keeps state and country in plain text" do
      expect(row).to include("state" => "IL", "country" => "US")
    end

    it "reads the values back" do
      expect(described_class.find(address.id)).to have_attributes(line1: "1 Main St", postal_code: "05401",
                                                                  latitude: 44.47, longitude: -73.21)
    end
  end
end
