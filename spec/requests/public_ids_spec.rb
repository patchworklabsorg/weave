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
