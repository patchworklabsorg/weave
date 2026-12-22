# frozen_string_literal: true

require "rails_helper"

# A superadmin gives and takes the permissions on a group (see GroupGrant).
RSpec.describe "Group grants in the admin panel", type: :request do
  let(:group) { create(:group, :team, name: "Design") }
  let(:person) { create(:user, :verified) }

  def give(**grant) = post(admin_group_grants_path(group), params: { group_grant: grant })

  context "when signed in as a superadmin" do
    let(:superadmin) { create(:user, :superadmin, :verified) }

    before { sign_in_via_magic_link(superadmin) }

    it "gives a permission to a user and takes it away" do
      give(email: person.email, permission: "manage_members", recursive: "0")

      grant = GroupGrant.sole
      expect(grant).to have_attributes(group:, grantee: person, permission: "manage_members", recursive: false, expires_at: nil, created_by: superadmin)
      get admin_group_path(group)
      expect(response.body).to include(person.email, "Manage members")

      delete admin_group_grant_path(group, grant)
      expect(GroupGrant.count).to eq(0)
    end

    it "gives a permission to a group, on the groups inside too, with an end" do
      leads = create(:group, :team, name: "Leads")

      give(grantee_group_id: leads.public_id, permission: "view", recursive: "1", expires_at: 2.days.from_now.strftime("%Y-%m-%dT%H:%M"))

      expect(GroupGrant.sole).to have_attributes(grantee: leads, recursive: true, expires_at: be_within(2.minutes).of(2.days.from_now))
      get admin_group_path(group)
      expect(response.body).to include("Leads", "Also on the groups inside")
    end

    it "says why it gives nothing" do
      give(email: "nobody@example.com", permission: "view")
      expect(flash[:alert]).to eq("No user or group matches that.")

      give(email: person.email, permission: "everything")
      expect(flash[:alert]).to be_present

      2.times { give(email: person.email, permission: "view") }
      expect(flash[:alert]).to include("was already given to them")
      expect(GroupGrant.count).to eq(1)
    end

    it "gives a permission again after it expired" do
      create(:group_grant, group:, grantee: person).update_column(:expires_at, 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations

      give(email: person.email, permission: "manage_members")

      expect(GroupGrant.sole.expires_at).to be_nil
    end

    it "shows a permission that comes from a group above, and warns that it outlives a membership" do
      parent = create(:group, :team, name: "Product")
      GroupNesting.create!(child_group: group, parent_group: parent)
      create(:group_grant, group: parent, grantee: person, recursive: true)
      get admin_group_path(group)
      expect(Nokogiri::HTML(response.body).at_css("#grants").text).to include(person.email, "Through Product")
      expect(response.body).not_to include("Only superadmins act on this group", "Their own permission on this group stays")

      create(:group_membership, group: parent, user: person)
      get admin_group_path(parent)
      expect(response.body).to include("Their own permission on this group stays")
    end

    it "gives nobody the members of a system group" do
      system_group = create(:group, :system)

      post admin_group_grants_path(system_group), params: { group_grant: { email: person.email, permission: "manage_members" } }

      expect(flash[:alert]).to include("system group")
      expect(GroupGrant.count).to eq(0)
    end
  end

  it "is closed to a plain admin, who can still read the list" do
    grant = create(:group_grant, group:, grantee: person)
    sign_in_via_magic_link(create(:user, :admin, :verified))

    give(email: create(:user).email, permission: "view")
    delete admin_group_grant_path(group, grant)
    expect(GroupGrant.all).to contain_exactly(grant)

    get admin_group_path(group)
    expect(response.body).to include(person.email)
    expect(response.body).not_to include("Give permission")
  end
end
