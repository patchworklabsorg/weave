# frozen_string_literal: true

require "rails_helper"

RSpec.describe DeveloperAppInvitations, :versioning do
  let(:owner) { create(:user, :verified, developer_mode: true) }

  before { stub_const("DeveloperAppInvitations::MAX_PER_DAY", 2) }

  def invite(app, email) = described_class.invite!(app, email:, by: owner)

  it "counts the invitations of an app that is gone" do
    first = create(:developer_app, owner:)
    invite(first, "one@example.com")
    invite(first, "two@example.com")
    first.destroy!

    expect { invite(create(:developer_app, owner:), "three@example.com") }.to raise_error(described_class::Error, /too many invitations today/)
  end

  it "counts a repeat invitation" do
    app = create(:developer_app, owner:)
    invitation = invite(app, "one@example.com")
    2.times do |round|
      described_class.end!(invitation.reload)
      PaperTrail.request(enabled: false) { invitation.update!(invited_at: 2.hours.ago) }
      next invite(app, "one@example.com") if round.zero?

      expect { invite(app, "one@example.com") }.to raise_error(described_class::Error, /too many invitations today/)
    end
  end
end
