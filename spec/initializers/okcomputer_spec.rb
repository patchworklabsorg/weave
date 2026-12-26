# frozen_string_literal: true

require "rails_helper"

RSpec.describe "The cache health check" do # rubocop:disable RSpec/DescribeClass
  def run_with(cache)
    allow(Rails).to receive(:cache).and_return(cache)
    OkComputer::Registry.fetch("cache").tap(&:run)
  end

  it "passes for a store that reports stats and is not Solid Cache, like Redis" do
    cache = ActiveSupport::Cache::MemoryStore.new
    def cache.stats = { "used_memory" => "1" }

    expect(run_with(cache)).to be_success
  end

  it "fails when the store does not keep what it is given" do
    expect(run_with(ActiveSupport::Cache::NullStore.new)).not_to be_success
  end
end
