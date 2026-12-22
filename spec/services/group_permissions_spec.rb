# frozen_string_literal: true

require "rails_helper"

RSpec.describe GroupPermissions do
  let(:user) { create(:user) }
  let(:product) { create(:group, :team) }
  let(:design) { create(:group, :team) }

  before { GroupNesting.create!(child_group: design, parent_group: product) }

  def give(group, permission, to: user, **) = create(:group_grant, group:, grantee: to, permission:, **)

  # The three questions must agree, so each example asks all of them.
  def permitted?(permission, group, who = user)
    can = described_class.can?(who, permission, group)
    expect(described_class.groups(who, permission).exists?(group.id)).to be(can)
    expect(described_class.holders(permission, group).exists?(who.id)).to be(can)
    can
  end

  it "gives nothing without a grant, also not to an admin or a member" do
    create(:group_membership, group: design, user:)

    expect(permitted?(:view, design)).to be(false)
    expect(described_class.can?(create(:user, :admin), :view, design)).to be(false)
    expect(described_class.can?(nil, :view, design)).to be(false)
  end

  it "lets a superadmin do everything except manage a system group by hand" do
    superadmin = create(:user, :superadmin)

    expect(GroupPermissions::GIVEN_BY.keys.map { |permission| described_class.can?(superadmin, permission, design) }).to all(be(true))
    expect(described_class.can?(superadmin, :manage_members, create(:group, :system))).to be(false)
  end

  it "gives each permission only what it names" do
    allowed = { "view" => [:view], "manage_members" => %i[view manage_members], "link_apps" => [:link_apps] }

    allowed.each do |permission, expected|
      holder = create(:user)
      give(design, permission, to: holder)

      expect(described_class::GIVEN_BY.keys.select { |asked| permitted?(asked, design, holder) }).to eq(expected)
    end
  end

  it "reaches the groups inside only with a recursive grant, and never the groups above" do
    grant = give(product, "manage_members")
    expect(permitted?(:manage_members, product)).to be(true)
    expect(permitted?(:manage_members, design)).to be(false)

    grant.update!(recursive: true)
    expect(permitted?(:manage_members, design)).to be(true)

    grant.destroy!
    give(design, "manage_members", recursive: true)
    expect(permitted?(:manage_members, product)).to be(false)
  end

  it "gives a group's permission to its effective members" do
    leads = create(:group, :team)
    give(product, "manage_members", to: leads, recursive: true)
    expect(permitted?(:manage_members, design)).to be(false)

    heads = create(:group, :team)
    GroupNesting.create!(child_group: heads, parent_group: leads)
    membership = create(:group_membership, group: heads, user:, added_by: create(:user, :superadmin))
    expect(permitted?(:manage_members, design)).to be(true)

    membership.destroy!
    expect(permitted?(:manage_members, design)).to be(false)
  end

  it "lets only a superadmin add people or groups that then get the permission" do
    leads, heads = create_list(:group, 2, :team)
    GroupNesting.create!(child_group: heads, parent_group: leads)
    [leads, heads, design].each { |group| give(group, "manage_members") }
    grant = give(create(:group), "view", to: leads)

    [leads, heads].each do |group|
      expect(GroupPolicy.new(user, group).add_member?).to be(false)
      expect(build(:group_membership, group:, added_by: user)).not_to be_valid
      expect(build(:group_membership, group:, added_by: create(:user, :superadmin))).to be_valid
    end
    Flipper.enable(:group_nesting)
    nesting = GroupNestingPolicy.new(user, GroupNesting.new(child_group: design, parent_group: heads))
    expect(nesting.create?).to be(false)

    grant.destroy!
    expect(GroupPolicy.new(user, heads).add_member?).to be(true)
    expect(nesting.create?).to be(true)
  end

  it "stops at the expiry of the grant" do
    give(design, "view", expires_at: 1.hour.from_now)
    expect(permitted?(:view, design)).to be(true)

    travel(2.hours) { expect(permitted?(:view, design)).to be(false) }
  end

  it "never lets a recursive grant manage a system group inside" do
    outer = create(:group)
    system_group = create(:group, :system)
    GroupNesting.create!(child_group: system_group, parent_group: outer)
    give(outer, "manage_members", recursive: true)

    expect(described_class.can?(user, :manage_members, system_group)).to be(false)
    expect(described_class.groups(user, :manage_members)).to contain_exactly(outer)
    expect(permitted?(:view, system_group)).to be(true)
  end

  it "ends with the group on either side" do
    leads = create(:group, :team)
    give(design, "view", to: leads)
    give(product, "view", to: leads)

    design.destroy!
    expect(GroupGrant.where(group: product)).to exist
    leads.destroy!
    expect(GroupGrant.count).to eq(0)
  end
end
