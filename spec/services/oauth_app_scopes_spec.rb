# frozen_string_literal: true

require "rails_helper"

RSpec.describe OauthAppScopes do
  describe ".merge_developer_edit" do
    def merge(submitted, existing) = described_class.merge_developer_edit(submitted:, existing:)

    it "drops a scope that a developer may not add" do
      expect(merge(%w[profile email admin slack], %w[profile])).to eq(%w[profile email])
    end

    it "keeps a scope an admin added, also when the form leaves it out" do
      expect(merge(%w[openid], %w[profile slack])).to eq(%w[openid slack])
    end

    it "handles a form with no scopes" do
      expect(merge(nil, %w[profile roles])).to eq(%w[roles])
    end
  end

  it "lists only scopes the server knows" do
    expect(described_class::THIRD_PARTY - Doorkeeper.config.scopes.to_a.map(&:to_s)).to be_empty
  end
end
