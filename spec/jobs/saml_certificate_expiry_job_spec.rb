# frozen_string_literal: true

require "rails_helper"

RSpec.describe SamlCertificateExpiryJob, type: :job do
  include ActiveJob::TestHelper

  let!(:owner) { create(:user, :owner, :verified) }

  before { create(:user, :superadmin, :verified) }

  def warnings_on(date)
    travel_to(date.in_time_zone.change(hour: 7)) { perform_enqueued_jobs { described_class.perform_now } }
    ActionMailer::Base.deliveries.select { |mail| mail.subject.include?("SAML") }.tap { ActionMailer::Base.deliveries.clear }
  end

  it "warns the owners 60 and 14 days before the end, and on no other day" do
    ends_on = SamlSigningKey.current.certificate.not_after.utc.to_date

    expect(warnings_on(ends_on - 60).map(&:to)).to eq([[owner.email]])
    expect(warnings_on(ends_on - 14).sole.text_part.body.to_s).to include("expires in 14 days")
    expect([61, 59, 15, 13].flat_map { |days| warnings_on(ends_on - days) }).to be_empty
  end

  it "warns about the next certificate too" do
    upcoming = SamlSigningKey.send(:test_pair)
    upcoming.certificate.not_after = 3.years.from_now
    allow(SamlSigningKey).to receive(:next_pair).and_return(upcoming)

    expect(warnings_on(upcoming.certificate.not_after.utc.to_date - 60).size).to eq(1)
  end

  it "does nothing before a key is configured" do
    allow(SamlSigningKey).to receive(:current).and_raise(SamlSigningKey::MissingKey)

    expect { described_class.perform_now }.not_to raise_error
  end
end
