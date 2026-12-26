# frozen_string_literal: true

require "rails_helper"

RSpec.describe Service::Key do
  it "is found by the raw key, which it does not store" do
    key = create(:service_key)

    # find_by_api_key is a real method that digests the key, not a dynamic finder.
    expect(described_class.find_by_api_key(key.api_key)).to eq(key) # rubocop:disable Rails/DynamicFindBy
    expect(described_class.find_by_api_key("pwl_wrong")).to be_nil # rubocop:disable Rails/DynamicFindBy
    expect(described_class.column_names).not_to include("api_key")
  end
end
