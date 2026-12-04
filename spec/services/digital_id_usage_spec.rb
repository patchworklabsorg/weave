# frozen_string_literal: true

require "rails_helper"

RSpec.describe DigitalIdUsage do
  include ActiveJob::TestHelper

  let(:verification) { create(:verification, verification_method: "digital_id_call", document_type: nil, id_document: nil) }
  let(:settings) { { monthly_free_credit_cents: 1000, price_per_check_cents: 33, alert_at_percent: [50, 80, 100], block_at_limit: false } }

  before { allow(described_class).to receive(:config).and_return(settings) }

  def start_checks(count, at: Time.current)
    ids = Array.new(count) { VerificationEvent.record!(verification, :digital_id_started, provider: "fake").id }
    VerificationEvent.where(id: ids).update_all(created_at: at) # rubocop:disable Rails/SkipsModelValidations
  end

  it "has the locked values in the config file" do
    allow(described_class).to receive(:config).and_call_original

    expect(described_class.config).to include(monthly_free_credit_cents: 1000, price_per_check_cents: 33, block_at_limit: false)
    expect(described_class.thresholds).to eq([50, 80, 100])
  end

  it "counts the checks started in this calendar month" do
    start_checks(3)
    start_checks(5, at: 2.months.ago)

    expect(described_class.checks_this_month).to eq(3)
    expect(described_class.cost_cents).to eq(99)
    expect(described_class.percent_used).to eq(9)
    expect(described_class.free_checks).to eq(30)
  end

  it "gives the highest threshold that the use reached" do
    expect(described_class.threshold_reached).to be_nil

    start_checks(16) # $5.28
    expect(described_class.threshold_reached).to eq(50)

    start_checks(9) # 25 checks, $8.25
    expect(described_class.threshold_reached).to eq(80)

    start_checks(6) # 31 checks, $10.23
    expect(described_class.threshold_reached).to eq(100)
  end

  it "blocks only with block_at_limit, when one more check would cost money" do
    start_checks(30) # $9.90: check 31 would go over $10
    expect(described_class).not_to be_blocked

    settings[:block_at_limit] = true
    expect(described_class).to be_blocked
  end

  it "does not block while a check still fits in the free credit" do
    settings[:block_at_limit] = true
    start_checks(29)

    expect(described_class).not_to be_blocked
  end

  describe "DigitalIdUsageJob" do
    let(:slack) { instance_double(SlackService, configured?: true, identity_channel: "C1") }
    let(:posted) { [] }

    before do
      allow(SlackService).to receive(:new).and_return(slack)
      allow(slack).to receive(:post_to_identity_channel) { |text| posted << text }
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
    end

    it "posts nothing under the first threshold" do
      start_checks(2)

      DigitalIdUsageJob.perform_now

      expect(posted).to be_empty
    end

    it "posts one alert for each threshold, one time" do
      start_checks(16)
      2.times { DigitalIdUsageJob.perform_now }

      expect(posted).to contain_exactly(a_string_including("50%", "16 checks", "$5.28", "$10.00"))

      start_checks(9)
      DigitalIdUsageJob.perform_now

      expect(posted.last).to include("80%")
    end

    it "says that the path is closed when block_at_limit stops it" do
      settings[:block_at_limit] = true
      start_checks(30)

      DigitalIdUsageJob.perform_now

      expect(posted.last).to include("closed the digital ID path")
    end
  end
end
