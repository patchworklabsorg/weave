# frozen_string_literal: true

require "rails_helper"

# == Schema Information
#
# Table name: sensitive_data_accesses
# Database name: primary
#
#  id         :bigint           not null, primary key
#  automatic  :boolean          default(FALSE), not null
#  reason     :text             not null
#  created_at :datetime         not null
#  admin_id   :bigint
#  user_id    :bigint           not null
#
# Indexes
#
#  index_sensitive_data_accesses_on_admin_id                (admin_id)
#  index_sensitive_data_accesses_on_user_id_and_created_at  (user_id,created_at)
#
# Foreign Keys
#
#  fk_rails_...  (admin_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
RSpec.describe SensitiveDataAccess, type: :model do
  let(:admin) { create(:user, :admin, :verified) }
  let(:member) { create(:user, :verified) }

  def access(**attrs) = described_class.create!(user: member, admin:, reason: "Support ticket 1234", **attrs)

  it "needs a real reason and an admin" do
    expect(described_class.new(user: member, admin:, reason: " short     ")).not_to be_valid
    expect(described_class.new(user: member, reason: "Support ticket 1234")).not_to be_valid
  end

  it "can't be changed" do
    expect { access.update!(reason: "Another reason entirely") }.to raise_error(ActiveRecord::ReadOnlyRecord)
  end

  describe ".open_for" do
    it "is open for 24 hours, for that admin and that member only" do
      record = access

      expect(described_class.open_for(admin:, user: member)).to eq(record)
      expect(described_class.open_for(admin: create(:user, :admin), user: member)).to be_nil
      expect(described_class.open_for(admin:, user: create(:user))).to be_nil
      travel(24.hours + 1.minute) { expect(described_class.open_for(admin:, user: member)).to be_nil }
    end

    it "does not open on an automatic record" do
      access(automatic: true)

      expect(described_class.open_for(admin:, user: member)).to be_nil
    end
  end

  describe ".record_routine!" do
    def record(users = member) = described_class.record_routine!(admin:, users:, reason: :guardian_consent)

    it "records once per member in 24 hours" do
      expect { 2.times { record } }.to change(described_class, :count).by(1)
      expect(described_class.last).to have_attributes(user: member, admin:, automatic: true, reason: "Guardian consent check")
      travel(25.hours) { expect { record }.to change(described_class, :count).by(1) }
    end

    it "records each member of a list, but never the admin's own details" do
      other = create(:user)

      expect { record([member, other, admin, member]) }.to change(described_class, :count).by(2)
      expect(admin.sensitive_data_accesses).to be_empty
    end

    it "still records after a manual access" do
      access

      expect { record }.to change(described_class, :count).by(1)
    end
  end

  it "outlives the admin's account and goes with the member's" do
    record = access
    admin.destroy!
    expect(record.reload.admin).to be_nil

    member.destroy!
    expect(described_class.exists?(record.id)).to be(false)
  end
end
