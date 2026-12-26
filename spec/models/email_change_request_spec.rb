# frozen_string_literal: true

require "rails_helper"

RSpec.describe EmailChangeRequest, type: :model do
  let(:user) { create(:user, :verified) }
  let(:address) { create(:email_address, :confirmed, user:) }

  it "stores the tokens encrypted" do
    request = described_class.start!(user, new_email: address.email)
    row = described_class.connection.select_one("SELECT * FROM email_change_requests WHERE id = #{request.id}")

    expect(row.values.map(&:to_s).join(" ")).not_to include(request.old_email_token)
    expect(described_class.for_token(request.old_email_token)).to eq(request)
  end

  it "does not find a request for a blank or unknown token" do
    create(:email_change_request, user:)

    expect(described_class.for_token(nil)).to be_nil
    expect(described_class.for_token("")).to be_nil
    expect(described_class.for_token("nope")).to be_nil
  end

  it "cancels the request before it" do
    first = described_class.start!(user, new_email: address.email)
    second = described_class.start!(user, new_email: address.email)

    expect(first.reload).to be_cancelled
    expect(first.verify_old_email!).to be(false)
    expect(second).to be_pending
  end

  it "cannot complete before the old address approved" do
    request = create(:email_change_request, user:, new_email: address.email)

    expect(request.verify_new_email!).to be(false)
    expect(user.reload.email).to eq(request.old_email)
  end

  it "completes only once" do
    request = create(:email_change_request, :approved, user:, new_email: address.email)

    expect(request.verify_new_email!).to be(true)
    expect(described_class.find(request.id).verify_new_email!).to be(false)
  end

  describe "a request that no longer applies" do
    let(:request) { create(:email_change_request, :approved, user:, new_email: address.email) }

    def expect_refused
      expect(request.verify_new_email!).to be(false)
      expect(user.reload.email).not_to eq(address.email)
    end

    it "is refused after it expired" do
      request.update!(expires_at: 1.minute.ago)
      expect_refused
    end

    it "is refused after it was cancelled" do
      request.cancel!
      expect_refused
    end

    it "is refused when the account is locked" do
      request
      user.lock!
      expect_refused
    end

    it "is refused when the new address was removed" do
      request
      address.destroy!
      expect_refused
    end

    it "is refused when the primary email changed in another way" do
      request
      user.update!(email: "by-admin@example.com")
      expect_refused
    end
  end

  it "can be cancelled while the account is locked, and stays cancelled after" do
    request = create(:email_change_request, :approved, user:, new_email: address.email)
    user.lock!

    expect(request.cancel!).to be(true)
    user.unlock!
    expect(request.verify_new_email!).to be(false)
  end

  it "ends the sign-in links that went to the old address" do
    link = User::MagicLink.issue!(user)
    create(:email_change_request, :approved, user:, new_email: address.email).verify_new_email!

    expect(link.reload).to be_expired
  end

  it "does not lock the account" do
    described_class.start!(user, new_email: address.email).verify_old_email!

    expect(user.reload.can_authenticate?).to be(true)
  end
end
