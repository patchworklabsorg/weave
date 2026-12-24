# frozen_string_literal: true

require "rails_helper"

# GET /id/:public_id — where a pasted public id goes.
#
# The command bar in any Patchwork app offers "Open usr_k5qx9z in Weave"
# without asking Weave anything, because a prefix belongs to one model in one
# app. Whether the record exists, and whether this person may see it, is
# decided here.
#
# Unlike the search endpoint this is a top-level navigation, so a redirect is
# correct rather than a bug.
RSpec.describe "Public ids", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:member) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace") }

  it "sends an admin to the page for the record" do
    sign_in_via_magic_link(admin)

    get public_id_path(member.public_id)

    expect(response).to redirect_to(admin_user_path(member))
  end

  it "sends a signed-out person to sign in, and comes back after" do
    get public_id_path(member.public_id)

    expect(response).to have_http_status(:redirect)
    expect(response.headers["Location"]).to include("/login")
  end

  # An id the viewer may not open and an id that does not exist must look the
  # same. Telling them apart would say that a record exists to someone who may
  # not see it.
  it "answers an id the viewer may not open exactly like an unknown one" do
    sign_in_via_magic_link(member)

    get public_id_path(admin.public_id)
    not_allowed = response

    expect(not_allowed).to have_http_status(:not_found)
    # Nothing about the record it names, not even that it is a user.
    expect(not_allowed.body).not_to include(admin.full_name)
    expect(not_allowed.body).not_to include(admin.email)
    expect(not_allowed.body).not_to include(admin_user_path(admin))

    get public_id_path("usr_doesnotexist")

    expect(response).to have_http_status(:not_found)
    expect(response.body).to include("does not name a page you can open")
  end

  # Every page a member can reach outside the admin panel. Each redirect is
  # followed, so a result is never a dead end.
  describe "a member" do
    def open_id(id, as:)
      sign_in_via_magic_link(as)
      get public_id_path(id)
    end

    it "reaches their own account by public id and by Weave ID, however it was pasted" do
      sign_in_via_magic_link(member)

      [member.public_id, member.public_id.upcase, member.p_id, member.p_id.downcase].each do |id|
        get public_id_path(id)
        expect(response).to redirect_to(profile_path), id
      end
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    it "reaches their own account by the old Weave ID of an account merged into it" do
      superadmin = create(:user, :superadmin, :verified)
      merge = create(:account_merge, :confirmed, survivor: member, requested_by: superadmin)
      old_id = merge.merged_user.p_id
      expect(AccountMerges.complete(merge, by: superadmin).errors).to eq([])

      open_id(old_id, as: member)

      expect(response).to redirect_to(profile_path)
    end

    it "reaches a group they can see, also through a grant on the group above it" do
      group = create(:group)
      child = GroupNesting.create!(parent_group: group, child_group: create(:group)).child_group
      create(:group_grant, group:, grantee: member, permission: "view", recursive: true)
      sign_in_via_magic_link(member)

      [group, child].each do |visible|
        get public_id_path(visible.public_id)
        expect(response).to redirect_to(group_path(visible))
        follow_redirect!
        expect(response).to have_http_status(:ok)
      end
    end

    it "reaches the developer page of an app they build" do
      app = create(:developer_app)
      collaborator = create(:developer_app_collaborator, :accepted, application: app).user

      [app.owner, collaborator].each do |developer|
        open_id(app.public_id, as: developer)
        expect(response).to redirect_to(developer_app_path(app))
        follow_redirect!
        expect(response).to have_http_status(:ok)
      end
    end

    it "reaches the access page of an app they own" do
      app = create(:oauth_application)
      AppOwner.create!(application: app, user: member)

      open_id(app.public_id, as: member)

      expect(response).to redirect_to(app_access_path(app))
      follow_redirect!
      expect(response).to have_http_status(:ok)
    end

    describe "with an id they may not open" do
      # Developer mode is on, so an invited app is refused for the invitation.
      let(:viewer) { create(:user, :verified, developer_mode: true) }
      let(:expired_grant) { build(:group_grant, grantee: viewer, expires_at: 1.day.ago).tap { |grant| grant.save!(validate: false) } }
      let(:hidden_records) do
        {
          "another person"                    => admin,
          "a group"                           => create(:group),
          "a group they are only a member of" => create(:group_membership, user: viewer).group,
          "a group with an expired grant"     => expired_grant.group,
          "an app"                            => create(:oauth_application),
          "an app they are only invited to"   => create(:developer_app_collaborator, user: viewer, email: viewer.email).application
        }
      end

      # The page, without the pasted id and the tokens that change per request.
      def not_found_page(id)
        get public_id_path(id)
        expect(response).to have_http_status(:not_found), id
        response.body.gsub(id, "ID").gsub(/(nonce|content|value)="[^"]*"/, "")
      end

      # The rule that keeps the 404 from telling a member which records exist.
      it "gets the same page as for an unknown id" do
        ids = hidden_records.transform_values(&:public_id).merge("another person's Weave ID" => admin.p_id)
        sign_in_via_magic_link(viewer)
        # The first page after sign-in carries the "Signed in." notice.
        not_found_page("usr_doesnotexist")
        unknown = not_found_page("usr_doesnotexist")

        ids.each { |what, id| expect(not_found_page(id)).to eq(unknown), what }
      end

      it "gets not found for their own app when developer mode is off" do
        app = create(:developer_app, owner: member)
        sign_in_via_magic_link(member)

        get public_id_path(app.public_id)

        expect(response).to have_http_status(:not_found)
      end
    end
  end

  it "answers an admin with not found for another admin, whose page they may not open" do
    sign_in_via_magic_link(admin)

    get public_id_path(create(:user, :admin, :verified).public_id)

    expect(response).to have_http_status(:not_found)
  end

  # A p_id carries no prefix and no separator, so the RECORDS lookup cannot be
  # asked about it. The registry still gives Weave the `PWL…` pattern, so every
  # bar in Patchwork draws "Open PWL… in Weave" first and Enter lands here.
  describe "a Weave ID" do
    it "sends an admin to the person's page" do
      sign_in_via_magic_link(admin)

      get public_id_path(member.p_id)

      expect(response).to redirect_to(admin_user_path(member))
    end

    it "accepts it however it was pasted" do
      sign_in_via_magic_link(admin)

      get public_id_path(member.p_id.downcase)

      expect(response).to redirect_to(admin_user_path(member))
    end

    it "sends the old id of a merged account to the survivor" do
      superadmin = create(:user, :superadmin, :verified)
      merge = create(:account_merge, :confirmed, survivor: member, requested_by: superadmin)
      old_id = merge.merged_user.p_id
      expect(AccountMerges.complete(merge, by: superadmin).errors).to eq([])
      sign_in_via_magic_link(admin)

      get public_id_path(old_id)

      expect(response).to redirect_to(admin_user_path(member))
    end

    it "answers a member exactly like an unknown id" do
      sign_in_via_magic_link(member)

      get public_id_path(admin.p_id)

      expect(response).to have_http_status(:not_found)
      expect(response.body).not_to include(admin.full_name)
      expect(response.body).not_to include(admin_user_path(admin))
    end

    it "answers an id in the right shape that names nobody with not found" do
      sign_in_via_magic_link(admin)

      get public_id_path("#{Weave.p_id_prefix}0000000000")

      expect(response).to have_http_status(:not_found)
    end
  end

  it "does not fall over on a malformed id" do
    sign_in_via_magic_link(admin)

    ["usr_", "usr_!!", "nope_k5qx9z12", "..", "%20"].each do |id|
      get "/id/#{id}"
      expect(response).to have_http_status(:not_found), id.inspect
    end
  end
end
