# frozen_string_literal: true

require "rails_helper"

RSpec.describe KeyCustody, ".lock_current_key_set!" do
  let!(:old_set) { active_key_set_without_holders.first }

  it "takes the new key set when a rotation ended during the wait for the lock" do
    old_set.update!(status: "retired")
    new_set = active_key_set_without_holders.first
    allow(described_class).to receive(:current_key_set).and_return(old_set, new_set)

    expect(described_class.lock_current_key_set!).to eq(new_set)
  end

  # A request has a query cache. A cached answer would give the old set again.
  it "reads the current key set from the database on each try" do
    reads = []
    subscriber = ActiveSupport::Notifications.subscribe("sql.active_record") do |event|
      reads << event.payload[:cached] if event.payload[:sql].match?(/FROM "key_custody_key_sets" WHERE .*"status"/)
    end

    KeyCustodyKeySet.cache { 2.times { described_class.lock_current_key_set! } }

    expect(reads.map(&:present?)).to eq([false, false])
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end

  it "raises when no key set is active" do
    old_set.update!(status: "retired")

    expect { described_class.lock_current_key_set! }.to raise_error(KeyCustody::NotSetUp)
  end
end
