# frozen_string_literal: true

require "rails_helper"
require Rails.root.join("db/migrate/20261222120000_create_group_grants")

# Each manager keeps what the role gave: no more and no longer.
RSpec.describe CreateGroupGrants do
  def migrate(direction) = ActiveRecord::Migration.suppress_messages { described_class.new.migrate(direction) }

  def manager(**)
    create(:group_membership, **).tap do |membership|
      Group::Membership.connection.execute("UPDATE group_memberships SET role = 'manager' WHERE id = #{membership.id}")
    end
  end

  it "turns each active manager into a grant with the same end" do
    added_by = create(:user)
    lasting = manager(added_by:)
    ending = manager(expires_at: 1.week.from_now)
    lapsed = manager(expires_at: 1.hour.from_now)
    lapsed.update_column(:expires_at, 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations
    create(:group_membership)

    migrate(:down)
    migrate(:up)
    GroupGrant.reset_column_information

    expect(GroupGrant.order(:id).map { |grant| [grant.group, grant.grantee, grant.permission, grant.recursive, grant.expires_at] })
      .to contain_exactly([lasting.group, lasting.user, "manage_members", false, nil],
                          [ending.group, ending.user, "manage_members", false, ending.reload.expires_at])
    expect(GroupGrant.find_by(grantee: lasting.user).created_by).to eq(added_by)
    expect(GroupPermissions.can?(lasting.user, :view, lasting.group)).to be(true)
  end
end
