# frozen_string_literal: true

require "rails_helper"

RSpec.describe BigRunLock do
  let(:path) { Rails.root.join("tmp/big_run_lock_spec_#{Process.pid}").to_s }

  after { FileUtils.rm_f(path) }

  it "is only for big runs, and never on CI" do
    big = Array.new(described_class::FILES, "a_spec.rb")
    expect(described_class.needed?(big, env: {})).to be true
    expect(described_class.needed?(big.drop(1), env: {})).to be false
    expect(described_class.needed?(big, env: { "CI" => "true" })).to be false
    expect(described_class.needed?(big, env: { "WEAVE_SPEC_LOCK" => "0" })).to be false
  end

  it "makes a second big run wait until the first one ends, and says so" do
    first = described_class.take(path:)
    out = StringIO.new
    second = Thread.new { described_class.take(path:, out:) }

    expect(second.join(0.3)).to be_nil
    expect(out.string).to include("pid #{Process.pid}", "waits")

    first.close
    expect(second.join(5)).to eq(second)
    second.value.close
  end
end
