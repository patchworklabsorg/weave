# frozen_string_literal: true

require "rails_helper"

# Groups will grant access to OAuth apps, so a change to a group is a change to
# who can use which app. Any admin may look; only a superadmin may change.
RSpec.describe "Admin groups", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:superadmin) { create(:user, :superadmin, :verified) }
  let(:member) { create(:user, :verified) }
  let!(:group) { create(:group, name: "Engineering", slug: "eng") }

  context "when signed in as a plain admin" do
    before { sign_in_via_magic_link(admin) }

    it "can list and view groups" do
      create(:group_membership, group: group, user: member)

      get admin_groups_path
      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Engineering")

      get admin_group_path(group)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(member.email)
      expect(response.body).not_to include("Add member")
    end

    it "lists the access groups of each app together, and counts members of the groups inside them" do
      app = create(:application_role).application
      team = create(:group_membership, group: create(:group, :team), user: member).group
      linked = %w[Alts Cases].map do |name|
        create(:group, name:, purpose: "access").tap do |access|
          create(:application_access_grant, application: app, grantee: access)
          GroupNesting.create!(parent_group: access, child_group: team)
        end
      end

      get admin_groups_path
      sections = Nokogiri::HTML(response.body).css("#groups_table details")
      section = sections.find { |node| node.at_css("h2").text == app.name }
      expect(section["open"]).to be_nil
      expect(section.css("a[data-row-link]").map(&:text)).to eq(linked.map(&:name))
      expect(section.css("td.num").map(&:text)).to eq(%w[1 1])
      expect(sections.find { |node| node.at_css("h2").text == "Teams" }["open"]).not_to be_nil
    end

    it "shows search results in one list" do
      get admin_groups_path(search: "engin")

      expect(response.body).to include("1 group", "Engineering")
      expect(Nokogiri::HTML(response.body).css("#groups_table details")).to be_empty
    end

    it "can't create, edit or delete a group" do
      post admin_groups_path, params: { group: { name: "Sneaky" } }
      expect(response).to redirect_to(admin_groups_path)
      expect(Group.exists?(name: "Sneaky")).to be(false)

      patch admin_group_path(group), params: { group: { name: "Renamed" } }
      expect(group.reload.name).to eq("Engineering")

      delete admin_group_path(group)
      expect(group.reload.deleted_at).to be_nil
    end

    it "can't add themselves or anyone else to a group" do
      post admin_group_memberships_path(group), params: { group_membership: { email: admin.email } }

      expect(response).to redirect_to(admin_groups_path)
      expect(group.users).to be_empty
    end

    it "can't remove a member" do
      membership = create(:group_membership, group: group, user: member)

      delete admin_group_membership_path(group, membership)

      expect(Group::Membership.exists?(membership.id)).to be(true)
    end
  end

  context "when signed in as a superadmin" do
    before { sign_in_via_magic_link(superadmin) }

    it "sets the purpose of a group, and lists only access groups on an app page" do
      post admin_groups_path, params: { group: { name: "Figma Users", purpose: "access" } }
      expect(Group.find_by!(slug: "figma-users")).to be_purpose_access
      post admin_groups_path, params: { group: { name: "Brand" } }
      expect(Group.find_by!(slug: "brand")).to be_purpose_team

      # The role adds a second list of groups to the page.
      get admin_oauth_application_path(create(:application_role).application)

      expect(response.body.scan(Group.find_by!(slug: "figma-users").public_id).size).to eq(2)
      expect(response.body).not_to include(Group.find_by!(slug: "brand").public_id)
    end

    it "creates a group and records who created it" do
      post admin_groups_path, params: { group: { name: "Design Team", description: "Designers" } }

      created = Group.find_by!(slug: "design-team")
      expect(response).to redirect_to(admin_group_path(created))
      expect(created.created_by).to eq(superadmin)
      expect(created).to be_manual
    end

    it "can't create a system group through the form" do
      post admin_groups_path, params: { group: { name: "Fake Staff", kind: "system" } }

      expect(Group.find_by!(slug: "fake-staff")).to be_manual
    end

    it "renames a group but keeps its slug" do
      patch admin_group_path(group), params: { group: { name: "Engineers", slug: "changed" } }

      expect(group.reload.name).to eq("Engineers")
      expect(group.slug).to eq("eng")
    end

    it "shows the form again when the input is not valid" do
      post admin_groups_path, params: { group: { name: "" } }

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "soft-deletes a group" do
      delete admin_group_path(group)

      expect(response).to redirect_to(admin_groups_path)
      expect(Group.with_deleted.find(group.id).deleted_at).to be_present
    end

    it "adds a member by email, with who added them and an optional expiry" do
      expires = 1.week.from_now.change(sec: 0)

      post admin_group_memberships_path(group),
           params: { group_membership: { email: member.email.upcase, expires_at: expires.strftime("%Y-%m-%dT%H:%M") } }

      membership = group.memberships.sole
      expect(response).to redirect_to(admin_group_path(group))
      expect(membership.user).to eq(member)
      expect(membership.added_by).to eq(superadmin)
      expect(membership.expires_at).to be_within(1.minute).of(expires)
    end

    it "says so when no user has the email" do
      post admin_group_memberships_path(group), params: { group_membership: { email: "nobody@example.com" } }

      expect(response).to redirect_to(admin_group_path(group))
      expect(flash[:alert]).to eq("No user has that email address.")
    end

    it "does not add the same person twice" do
      create(:group_membership, group: group, user: member)

      post admin_group_memberships_path(group), params: { group_membership: { email: member.email } }

      expect(flash[:alert]).to include("already in this group")
      expect(group.memberships.count).to eq(1)
    end

    it "removes a member" do
      membership = create(:group_membership, group: group, user: member)

      delete admin_group_membership_path(group, membership)

      expect(response).to redirect_to(admin_group_path(group))
      expect(Group::Membership.exists?(membership.id)).to be(false)
    end

    it "shows the user's groups on their admin page" do
      create(:group_membership, group: group, user: member)

      get admin_user_path(member)

      expect(response.body).to include("Engineering")
    end

    context "with a system group" do
      let!(:system_group) { SystemGroups.ensure_groups!.fetch("staff") }

      it "refuses hand edits, deletion and member changes" do
        patch admin_group_path(system_group), params: { group: { name: "Renamed" } }
        expect(response).to redirect_to(admin_group_path(system_group))
        expect(system_group.reload.name).to eq("Staff")

        delete admin_group_path(system_group)
        expect(system_group.reload.deleted_at).to be_nil

        post admin_group_memberships_path(system_group), params: { group_membership: { email: member.email } }
        expect(system_group.memberships).to be_empty
      end
    end
  end
end
