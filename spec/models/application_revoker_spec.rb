# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: application_revokers
# Database name: primary
#
#  id                :bigint           not null, primary key
#  adapter           :string           not null
#  secret_ciphertext :text
#  url               :string           not null
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  application_id    :bigint           not null
#
# Indexes
#
#  index_application_revokers_on_application_id  (application_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (application_id => oauth_applications.id) ON DELETE => cascade
#
RSpec.describe ApplicationRevoker do
  let(:revoker) { create(:application_revoker) }

  it "makes a secret, stores it encrypted, and makes a new one for a new URL" do
    first = revoker.secret
    expect(first).to match(/\A\h{64}\z/)
    expect(revoker.secret_ciphertext).not_to include(first)

    revoker.update!(url: "https://other.example.com/revoke")

    expect(revoker.reload.secret).to match(/\A\h{64}\z/)
    expect(revoker.secret).not_to eq(first)
  end

  it "keeps the secret when the URL stays the same" do
    first = revoker.secret
    revoker.update!(url: " #{revoker.url} ")

    expect(revoker.reload.secret).to eq(first)
  end

  it "drops the secret with a change to Back-Channel Logout, and makes a new one on the way back" do
    first = revoker.secret
    revoker.update!(adapter: "backchannel_logout")
    expect(revoker.reload.secret).to be_nil

    revoker.update!(adapter: "webhook")
    expect(revoker.reload.secret).to match(/\A\h{64}\z/)
    expect(revoker.secret).not_to eq(first)
  end

  it "keeps the secret out of the change history" do
    expect { revoker.rotate_secret! }.to change { revoker.versions.where(event: "update").count }.by(1)

    expect(revoker.versions.map { |version| version.attributes.to_s }.join).not_to include("secret_ciphertext")
  end

  it "keeps the old secret when the row is not valid" do
    old = revoker.secret
    revoker.update_columns(url: "ftp://wiki.example.com") # rubocop:disable Rails/SkipsModelValidations

    expect { revoker.rotate_secret! }.to raise_error(ActiveRecord::RecordInvalid)
    expect(described_class.find(revoker.id).secret).to eq(old)
  end

  it "refuses an address that Weave can't call" do
    ["ftp://wiki.example.com", "not a url", "https://", "https://user:pw@wiki.example.com", "https://wiki.example.com/#x", ""].each do |url|
      expect(build(:application_revoker, url:)).not_to be_valid, url
    end
  end

  it "needs https in production" do
    allow(WebhookUrlGuard).to receive(:https_only?).and_return(true)

    expect(build(:application_revoker, url: "http://wiki.example.com/revoke")).not_to be_valid
  end

  it "goes away with its app" do
    call = RevokerCall.start_test(revoker, create(:user))
    revoker.application.destroy!

    expect(described_class.exists?(revoker.id)).to be(false)
    expect(RevokerCall.exists?(call.id)).to be(false)
  end
end
