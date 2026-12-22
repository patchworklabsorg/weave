# frozen_string_literal: true

require "rails_helper"

# The confirm box of a member removal and of a group delete says what people
# lose (GroupRemovalImpact, GroupRemovalHelper).
RSpec.describe "Group removal summary", type: :request do
  let(:manager) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:member) { create(:user, :verified, :accepted_code_of_conduct, first_name: "Ada", last_name: "Lovelace") }
  let(:group) { create(:group, name: "Reviewers", slug: "reviewers") }
  let(:krater) { restricted_app("Krater") }
  let!(:membership) { create(:group_membership, group:, user: member) }

  def restricted_app(name, **attributes)
    Doorkeeper::Application.create!(name:, redirect_uri: "https://client.example.com/cb", access_policy: "restricted", **attributes)
  end

  def grant(application, grantee) = ApplicationAccessGrant.create!(application:, grantee:)

  def confirm_for(path)
    form = Nokogiri::HTML(response.body).at_css("form[action='#{path}']:has(input[value='delete'])")
    form.at_css("[data-turbo-confirm]")["data-turbo-confirm"]
  end

  context "when a manager looks at the group page" do
    before do
      create(:group_membership, group:, user: manager)
      create(:group_grant, group:, grantee: manager)
      sign_in_via_magic_link(manager)
    end

    def member_confirm
      get group_path(group)
      confirm_for(group_member_path(group, membership))
    end

    it "asks only for a confirmation when the member loses nothing" do
      grant(krater, group)
      grant(krater, member)

      expect(member_confirm).to eq("Remove Ada Lovelace from Reviewers?")
    end

    it "lists the apps, app roles and patch roles the member loses" do
      grant(krater, group)
      ApplicationRole.create!(application: krater, key: "reviewer", name: "Reviewer").assignments.create!(assignee: group)
      create(:patch, slug: "ganymede", name: "Project Ganymede").roles.create!(key: "viewer", name: "Viewer").assignments.create!(assignee: group)

      expect(member_confirm).to eq(<<~TEXT.strip)
        Remove Ada Lovelace from Reviewers?

        App access lost: Krater.
        App roles lost: Reviewer in Krater.
        Patch roles lost: Viewer in Project Ganymede.
      TEXT
    end

    it "counts but does not name an app the manager can't see, and its roles" do
      hidden = restricted_app("Secret Vault", requires_verification: true)
      [krater, hidden].each { |application| grant(application, group) }
      ApplicationRole.create!(application: hidden, key: "keeper", name: "Vault Keeper").assignments.create!(assignee: group)

      expect(member_confirm).to include("App access lost: Krater and 1 app you can't see.", "App roles lost: 1 app role you can't see.")
      expect(response.body).not_to include("Secret Vault")
      expect(response.body).not_to include("Vault Keeper")
    end

    it "names an app whose access requests the manager decides" do
      vault = restricted_app("Vault", requires_verification: true)
      grant(vault, group)
      vault.update!(access_request_group: group)

      expect(member_confirm).to include("App access lost: Vault.")
    end

    it "does not tell the manager who has not accepted the code of conduct" do
      group.update!(waives_code_of_conduct: true)
      member.update!(slack_coc_accepted_at: nil)

      expect(member_confirm).to eq("Remove Ada Lovelace from Reviewers?")
    end
  end

  context "when a superadmin looks at the admin group page" do
    before { sign_in_via_magic_link(create(:user, :superadmin, :verified)) }

    it "names every app on a member removal, also one the superadmin can't use" do
      grant(krater, group)

      get admin_group_path(group)

      expect(confirm_for(admin_group_membership_path(group, membership))).to eq("Remove Ada Lovelace from Reviewers?\n\nApp access lost: Krater.")
    end

    it "counts the members who lose each app on a group delete" do
      quilt = restricted_app("Quilt")
      [krater, quilt].each { |application| grant(application, group) }
      create(:group_membership, group:, user: manager)
      grant(quilt, manager)

      get admin_group_path(group, search: "Ada")

      expect(confirm_for(admin_group_path(group))).to eq(
        "Delete Reviewers? All members will be removed from it.\n\nApp access lost: Krater (2 members) and Quilt (1 member)."
      )
    end

    it "warns about a lost code of conduct waiver" do
      group.update!(waives_code_of_conduct: true)
      member.update!(slack_coc_accepted_at: nil)

      get admin_group_path(group)

      expect(confirm_for(admin_group_membership_path(group, membership))).to include("They lose the Code of Conduct waiver.")
      expect(confirm_for(admin_group_path(group))).to include("Code of Conduct waiver lost: 1 member.")
    end
  end
end
