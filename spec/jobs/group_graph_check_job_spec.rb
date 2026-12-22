# frozen_string_literal: true

require "rails_helper"

RSpec.describe GroupGraphCheckJob do
  let(:user) { create(:user, :verified) }
  let(:membership) { create(:group_membership, user:) }

  it "does nothing when the tables are right" do
    membership

    expect { described_class.perform_now }.not_to raise_error
  end

  it "repairs a write that went around GroupGraph, and fails so a person sees it" do
    Group::Membership.where(id: membership.id).delete_all

    expect { described_class.perform_now }
      .to raise_error(described_class::Drift, /delete user_id=#{user.id}/)
      .and have_enqueued_job(RevokeLostAppAccessJob).with(user_id: user.id)
    expect(user.effective_groups).not_to include(membership.group)
    expect { described_class.perform_now }.not_to raise_error
  end

  it "reports a closure that was wrong, also with nobody in the groups" do
    nesting = GroupNesting.create!(child_group: create(:group), parent_group: create(:group))
    GroupNesting.where(id: nesting.id).delete_all

    expect { described_class.perform_now }.to raise_error(described_class::Drift, /closure .*group_id=#{nesting.parent_group_id}/)
  end
end
