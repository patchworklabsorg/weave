# frozen_string_literal: true

require "rails_helper"

# encoded_ids 1.x salted this model with the default table name, "entries".
# The public ids that exist today depend on it.
RSpec.describe ThreadCount::Entry, ".encode_id" do
  around do |example|
    previous = described_class.hashid_salt
    described_class.hashid_salt = "pin-salt"
    example.run
  ensure
    described_class.hashid_salt = previous
  end

  it "keeps the id that encoded_ids 1.x made for a fixed salt" do
    expect(described_class.encode_id(42)).to eq("pq72s6oy")
  end

  it "decodes that id" do
    expect(described_class.decode_id("pq72s6oy")).to eq(42)
  end
end
