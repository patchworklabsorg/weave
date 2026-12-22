# frozen_string_literal: true

require "rails_helper"

# /apps/:id/access: an app owner links groups to their app and names them for
# the app (see AppOwner and AppGroupName).
RSpec.describe "App owners", type: :request do
  let(:owner) { create(:user, :verified) }
  let(:application) { create(:oauth_application, name: "Figma", access_policy: "restricted") }
  let(:designers) { create(:group, name: "Figma Users") }

  def own(user = owner) = AppOwner.create!(application:, user:)

  def may_link(*groups) = groups.each { |group| create(:group_grant, group:, grantee: owner, permission: "link_apps") }

  def linked = AppAccess.linked_groups(application)

  context "when signed in as the owner" do
    before do
      own
      sign_in_via_magic_link(owner)
    end

    it "links a group with a name, renames it and unlinks it" do # rubocop:disable RSpec/MultipleExpectations
      may_link(designers)
      create(:group, name: "Secret Group")

      get groups_path
      expect(response.body).to include("Apps you own", app_access_path(application))
      get app_access_path(application)
      expect(response.body).to include("Figma Users")
      expect(response.body).not_to include("Secret Group")

      post app_group_links_path(application), params: { group_id: designers.public_id, claim_name: "designers" }
      expect(ApplicationAccessGrant.sole).to have_attributes(application:, grantee: designers, created_by: owner)
      expect(application.app_group_names.sole).to have_attributes(group: designers, claim_name: "designers")

      patch app_group_link_path(application, designers), params: { claim_name: "makers" }
      expect(application.app_group_names.sole.claim_name).to eq("makers")

      expect { delete app_group_link_path(application, designers) }.to have_enqueued_job(RevokeLostAppAccessJob).with(application_id: application.id)
      expect(linked).to be_empty
      expect(AppGroupName.count).to eq(0)
    end

    it "touches no group without the link_apps permission" do
      create(:application_access_grant, application:, grantee: designers)
      create(:group_grant, group: designers, grantee: owner, permission: "manage_members")
      other = create(:group)

      post app_group_links_path(application), params: { group_id: other.public_id }
      patch app_group_link_path(application, designers), params: { claim_name: "designers" }
      delete app_group_link_path(application, designers)

      expect(linked).to contain_exactly(designers)
      expect(AppGroupName.count).to eq(0)
    end

    it "links no team" do
      team = create(:group, :team, name: "Design")
      may_link(team)

      post app_group_links_path(application), params: { group_id: team.public_id }

      expect(flash[:alert]).to include("Design is a team")
      expect(linked).to be_empty
    end

    it "shows a group that a role links, and does not unlink it" do
      may_link(designers)
      create(:application_role_assignment, role: create(:application_role, application:), assignee: designers)

      get app_access_path(application)
      expect(response.body).to include("Through a role")
      delete app_group_link_path(application, designers)

      expect(response).to have_http_status(:not_found)
      expect(linked).to contain_exactly(designers)
    end

    it "says so when a role still links the group, and keeps its name" do
      may_link(designers)
      create(:application_role_assignment, role: create(:application_role, application:), assignee: designers)
      post app_group_links_path(application), params: { group_id: designers.public_id, claim_name: "designers" }

      delete app_group_link_path(application, designers)

      expect(flash[:notice]).to include("still linked to Figma through a role")
      expect(AppGroupName.sole.claim_name).to eq("designers")

      post app_group_links_path(application), params: { group_id: designers.public_id, claim_name: "makers" }
      expect(flash[:alert]).to include('already calls Figma Users "designers"')
      expect(AppGroupName.sole.claim_name).to eq("designers")
    end

    it "cancels the access requests that wait for the group" do
      may_link(designers)
      create(:application_access_grant, application:, grantee: designers)
      application.update!(access_request_group: designers)
      request = AccessRequest.create!(user: create(:user, :verified), application:, group: designers, reason: "Please")

      delete app_group_link_path(application, designers)

      expect(request.reload.status).to eq("cancelled")
    end

    it "cancels them too when the role that linked the group is deleted" do
      role = create(:application_role, application:)
      create(:application_role_assignment, role:, assignee: designers)
      application.update!(access_request_group: designers)
      request = AccessRequest.create!(user: create(:user, :verified), application:, group: designers, reason: "Please")

      role.destroy!

      expect(request.reload.status).to eq("cancelled")
    end

    it "links a group with a permission that a group holds on a group above it" do
      parent = create(:group)
      leads = create(:group, :team)
      GroupNesting.create!(child_group: designers, parent_group: parent)
      create(:group_membership, group: leads, user: owner)
      create(:group_grant, group: parent, grantee: leads, permission: "link_apps", recursive: true)

      post app_group_links_path(application), params: { group_id: designers.public_id }

      expect(linked).to contain_exactly(designers)
    end

    it "can't touch another app" do
      may_link(designers)
      other = create(:oauth_application)

      get app_access_path(other)
      expect(response).to redirect_to(profile_path)
      patch app_access_path(other), params: { uses_group_claim_names: true }
      post app_group_links_path(other), params: { group_id: designers.public_id }

      expect(AppAccess.linked_groups(other)).to be_empty
      expect(other.reload.uses_group_claim_names).to be(false)
    end

    # CUJ 4 of docs/designs/nested-groups.md.
    it "switches the app to its own names when every group has one" do
      staff = create(:group, name: "All Staff", slug: "all-staff")
      may_link(designers, staff)
      [designers, staff].each { |group| create(:application_access_grant, application:, grantee: group) }
      member = create(:user)
      [designers, staff].each { |group| create(:group_membership, group:, user: member) }

      patch app_group_link_path(application, designers), params: { claim_name: "designers" }
      patch app_access_path(application), params: { uses_group_claim_names: true }
      expect(flash[:alert]).to include("All Staff")
      expect(AppAccess.group_slugs(member, application.reload)).to eq(%w[all-staff figma-users])

      patch app_group_link_path(application, staff), params: { claim_name: "employees" }
      patch app_access_path(application), params: { uses_group_claim_names: true }
      expect(AppAccess.group_slugs(member, application.reload)).to eq(%w[designers employees])

      patch app_group_link_path(application, staff), params: { claim_name: "" }
      expect(flash[:alert]).to be_present
      expect(AppAccess.group_slugs(member, application)).to eq(%w[designers employees])
    end

    it "goes back to slugs, and records who changed it" do
      create(:application_access_grant, application:, grantee: designers)
      application.app_group_names.create!(group: designers, claim_name: "designers")
      application.update!(uses_group_claim_names: true)
      member = create(:group_membership, group: designers).user

      patch app_access_path(application), params: { uses_group_claim_names: false }

      expect(AppAccess.group_slugs(member, application.reload)).to eq(%w[figma-users])
      expect(application.versions.last).to have_attributes(event: "update", whodunnit: owner.id.to_s)
      expect(application.versions.last.object.to_s).not_to include(application.secret)
    end
  end

  it "is closed to someone who holds only link_apps" do
    may_link(designers)
    sign_in_via_magic_link(owner)

    post app_group_links_path(application), params: { group_id: designers.public_id }

    expect(response).to redirect_to(profile_path)
    expect(linked).to be_empty
  end

  it "changes nothing while an admin impersonates the owner" do
    own
    may_link(designers)
    sign_in_via_magic_link(create(:user, :owner, :verified))
    post impersonate_admin_user_path(owner)

    post app_group_links_path(application), params: { group_id: designers.public_id }
    patch app_access_path(application), params: { uses_group_claim_names: true }

    expect(linked).to be_empty
    expect(application.reload.uses_group_claim_names).to be(false)
  end

  describe "naming owners in the admin panel" do
    it "is open to a superadmin" do
      sign_in_via_magic_link(create(:user, :superadmin, :verified))

      post admin_oauth_application_owners_path(application), params: { owner: { email: owner.email } }
      expect(application.owners).to contain_exactly(owner)
      get admin_oauth_application_path(application)
      expect(response.body).to include(owner.email)

      delete admin_oauth_application_owner_path(application, AppOwner.sole)
      expect(AppOwner.count).to eq(0)
    end

    it "is closed to a plain admin" do
      sign_in_via_magic_link(create(:user, :admin, :verified))

      post admin_oauth_application_owners_path(application), params: { owner: { email: owner.email } }

      expect(AppOwner.count).to eq(0)
    end
  end

  describe "linking in the admin panel, for an app with its own names" do
    before do
      application.update!(uses_group_claim_names: true)
      sign_in_via_magic_link(create(:user, :superadmin, :verified))
    end

    it "needs the name in the same form" do
      post admin_oauth_application_access_grants_path(application), params: { access_grant: { group_id: designers.public_id } }
      expect(flash[:alert]).to include("Figma Users needs one")
      expect(linked).to be_empty

      role = create(:application_role, application:)
      post admin_oauth_application_role_assignments_path(application, role), params: { assignment: { group_id: designers.public_id, claim_name: "" } }
      expect(linked).to be_empty

      post admin_oauth_application_role_assignments_path(application, role), params: { assignment: { group_id: designers.public_id, claim_name: "designers" } }
      expect(linked).to contain_exactly(designers)
    end

    it "keeps no name when the link fails" do
      team = create(:group, :team)

      post admin_oauth_application_access_grants_path(application), params: { access_grant: { group_id: team.public_id, claim_name: "team" } }

      expect(AppGroupName.count).to eq(0)
    end
  end
end
