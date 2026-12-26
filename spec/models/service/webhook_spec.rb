# frozen_string_literal: true

require "rails_helper"

RSpec.describe Service::Webhook do
  it "rejects an event that Weave does not send" do
    webhook = build(:service_webhook, event_type: "user.exploded")

    expect(webhook).not_to be_valid
    expect(webhook.errors[:event_type]).to be_present
  end

  it "needs an https URL in production" do
    allow(Rails.env).to receive(:production?).and_return(true)

    expect(build(:service_webhook, url: "http://hooks.example.com/")).not_to be_valid
    expect(build(:service_webhook, url: "https://hooks.example.com/")).to be_valid
  end

  it "turns off after 10 failures" do
    webhook = create(:service_webhook, failure_count: 8)

    webhook.record_failure!
    expect(webhook).to be_active

    webhook.record_failure!
    expect(webhook.reload).to be_inactive
  end
end
