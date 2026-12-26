# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: social_profiles
# Database name: primary
#
#  id                 :bigint           not null, primary key
#  provider           :string           not null
#  student            :boolean
#  student_checked_at :datetime
#  uid                :string           not null
#  username           :string           not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  user_id            :bigint           not null
#
# Indexes
#
#  index_social_profiles_on_provider_and_uid      (provider,uid) UNIQUE
#  index_social_profiles_on_user_id_and_provider  (user_id,provider) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (user_id => users.id)
#
RSpec.describe SocialProfile do
  let(:user) { create(:user, :verified) }

  it "links one account of each site per member" do
    user.social_profiles.create!(provider: "github", uid: "1", username: "first")

    second = user.social_profiles.build(provider: "github", uid: "2", username: "second")

    expect(second).not_to be_valid
    expect(second.errors[:provider]).to be_present
  end

  it "links each account to one member only" do
    user.social_profiles.create!(provider: "github", uid: "1", username: "octocat")

    taken = create(:user, :verified).social_profiles.build(provider: "github", uid: "1", username: "octocat")

    expect(taken).not_to be_valid
    expect(taken.errors[:uid]).to be_present
  end

  it "refuses a provider that Weave does not support" do
    expect(user.social_profiles.build(provider: "myspace", uid: "1", username: "tom")).not_to be_valid
  end

  it "builds the profile URL from the username" do
    profile = described_class.new(provider: "github", username: "octo cat")

    expect(profile.profile_url).to eq("https://github.com/octo%20cat")
    expect(profile.provider_name).to eq("GitHub")
  end

  describe "#assign_account" do
    let(:profile) do
      user.social_profiles.create!(provider: "github", uid: "1", username: "octocat", student: true, student_checked_at: 1.month.ago)
    end

    it "keeps the last known student status when the new one is unknown" do
      expect { profile.assign_account(uid: "1", username: "renamed") }.not_to(change { [profile.student, profile.student_checked_at] })
    end

    it "replaces the student status when GitHub says it ended" do
      profile.assign_account(uid: "1", username: "octocat", student: false)

      expect(profile).to have_attributes(student: false, student_checked_at: be_within(1.minute).of(Time.current))
    end

    it "drops the student status of the old account when another account replaces it" do
      profile.assign_account(uid: "2", username: "other")

      expect(profile).to have_attributes(student: nil, student_checked_at: nil)
    end
  end

  it "keeps the student status out of the history, which outlives an unlink" do
    profile = user.social_profiles.create!(provider: "github", uid: "1", username: "octocat", student: true, student_checked_at: Time.current)
    profile.destroy!

    versions = PaperTrail::Version.where(item_type: "SocialProfile", item_id: profile.id)
    expect(versions.order(:id).pluck(:event)).to eq(%w[create destroy])
    expect(versions.map { |version| [version.object, version.try(:object_changes)] }.to_s).not_to include("student")
  end

  it "offers only the providers that have an OAuth client" do
    expect(described_class.configured_providers).to eq(%w[github])
    expect(described_class.authorize_origins).to eq(%w[https://github.com])

    allow(Rails.application.config.x).to receive(:social_providers).and_return([])

    expect(described_class.configured_providers).to be_empty
  end
end
