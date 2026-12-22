# frozen_string_literal: true

require "rails_helper"

# A group manager adds and removes members outside the admin panel (see
# GroupPermissions and Group::MembershipPolicy). A superadmin makes managers
# (admin_group_grants_spec.rb).
RSpec.describe "Group managers", type: :request do
  let(:manager) { create(:user, :verified) }
  let(:member) { create(:user, :verified) }
  let(:group) { create(:group, name: "Reviewers", slug: "reviewers") }

  before { create(:group_grant, group:, grantee: manager) }

  context "when signed in as a manager" do
    before { sign_in_via_magic_link(manager) }

    it "lists the groups they manage" do
      create(:group, name: "Other Group")

      get groups_path

      expect(response.body).to include("Reviewers")
      expect(response.body).not_to include("Other Group")
    end

    it "adds a member" do
      post group_members_path(group), params: { group_membership: { email: member.email } }

      expect(response).to redirect_to(group_path(group))
      expect(group.memberships.find_by(user: member)).to have_attributes(added_by: manager)
    end

    it "adds a member until a date" do
      post group_members_path(group), params: { group_membership: { email: member.email, expires_at: 2.days.from_now.strftime("%Y-%m-%dT%H:%M") } }

      expect(group.memberships.find_by(user: member).expires_at).to be_within(2.minutes).of(2.days.from_now)
    end

    it "removes a member" do
      membership = create(:group_membership, group:, user: member)

      delete group_member_path(group, membership)

      expect(Group::Membership.exists?(membership.id)).to be(false)
    end

    it "leaves another manager's permission when it removes them as a member" do
      membership = create(:group_membership, group:, user: member)
      create(:group_grant, group:, grantee: member)

      delete group_member_path(group, membership)

      expect(Group::Membership.exists?(membership.id)).to be(false)
      expect(GroupPermissions.can?(member, :manage_members, group)).to be(true)
    end

    it "can't add members to a sponsored project group" do
      group.update!(waives_code_of_conduct: true)

      post group_members_path(group), params: { group_membership: { email: member.email } }

      expect(response).to redirect_to(profile_path)
      expect(group.users).not_to include(member)
    end

    it "can't manage a group they don't manage" do
      other_group = create(:group)

      get group_path(other_group)
      expect(response).to redirect_to(profile_path)

      post group_members_path(other_group), params: { group_membership: { email: member.email } }
      expect(other_group.users).to be_empty
    end
  end

  it "keeps plain members out" do
    create(:group_membership, group:, user: member)
    sign_in_via_magic_link(member)

    get group_path(group)
    expect(response).to redirect_to(profile_path)

    post group_members_path(group), params: { group_membership: { email: create(:user).email } }
    expect(group.memberships.count).to eq(1)
  end

  it "stops being a manager when the grant expires" do
    create(:group_membership, group:, user: manager)
    GroupGrant.sole.update_column(:expires_at, 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations
    sign_in_via_magic_link(manager)

    get group_path(group)
    expect(response).to redirect_to(profile_path)

    ExpireGroupMembershipsJob.perform_now
    expect(GroupGrant.count).to eq(0)
  end

  it "shows the members and no controls to someone who may only see the group" do
    create(:group_membership, group:, user: member)
    viewer = create(:user, :verified)
    create(:group_grant, group:, grantee: viewer, permission: "view")
    sign_in_via_magic_link(viewer)

    get group_path(group)
    expect(response.body).to include(member.email)
    expect(response.body).not_to include("Add a member", "Remove", "Access requests", "sponsored project")

    post group_members_path(group), params: { group_membership: { email: viewer.email } }
    delete group_member_path(group, Group::Membership.sole)
    expect(group.users).to contain_exactly(member)
  end

  it "shows a system group to someone who may see it" do
    staff = create(:group, :system, name: "All staff", slug: "system-staff")
    viewer = create(:user, :verified)
    create(:group_grant, group: staff, grantee: viewer, permission: "view")
    sign_in_via_magic_link(viewer)

    get group_path(staff)

    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Add a member", "sponsored project")
  end
end
