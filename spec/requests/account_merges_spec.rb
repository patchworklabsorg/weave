# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Account merges", type: :request do
  let(:admin) { create(:user, :superadmin, :verified) }
  let(:survivor) { create(:user, :verified, email: "keep@example.com") }
  let!(:merged) { create(:user, :unverified, email: "old@example.com") }

  it "goes from the request to the merge" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
    sign_in_via_magic_link(admin)
    get new_admin_account_merge_path(survivor: survivor.p_id)
    expect(response.body).to include(survivor.p_id)

    post admin_account_merges_path, params: { survivor: survivor.p_id, merged: "old@example.com", reason: "Same person." }
    merge = AccountMerge.sole
    expect(response).to redirect_to(admin_account_merge_path(merge))

    AccountMerge::SIDES.each { |side| post account_merge_confirmation_path(token: merge.link_token(side)) }
    get admin_account_merge_path(merge)
    expect(response.body).to include("Merge accounts")
    get admin_account_merges_path
    expect(response.body).to include("2 of 2 confirmed")

    old_id = merged.p_id
    patch complete_admin_account_merge_path(merge)
    follow_redirect!
    expect(response.body).to include("The accounts were merged.", "Email address: 1")

    get admin_user_path(old_id)
    expect(response).to redirect_to(admin_user_path(survivor))
    follow_redirect!
    expect(response.body).to include(old_id)
    get admin_users_path(search: old_id)
    expect(response.body).to include("keep@example.com")
    get admin_search_path(q: old_id)
    expect(response.parsed_body.pluck("path")).to eq([admin_user_path(survivor)])
    get user_initials_path(old_id)
    expect(response).to have_http_status(:ok)
  end

  it "shows why accounts can't merge" do
    create(:knot, user: merged)
    sign_in_via_magic_link(admin)

    post admin_account_merges_path, params: { survivor: survivor.p_id, merged: merged.p_id, reason: "x" }

    expect(response).to have_http_status(:unprocessable_content)
    expect(response.body).to include("passed identity verification")
    expect(AccountMerge.count).to eq(0)
  end

  it "is closed to an admin who is not a superadmin" do
    merge = create(:account_merge, :confirmed, survivor:, merged_user: merged)
    sign_in_via_magic_link(create(:user, :admin, :verified))

    [-> { get admin_account_merges_path }, -> { patch complete_admin_account_merge_path(merge) }].each do |request|
      request.call
      expect(response).to redirect_to(admin_root_path)
    end
    expect(merge.reload).to be_pending
  end

  describe "the owner's page" do
    let(:merge) { create(:account_merge, survivor:, merged_user: merged) }

    it "changes nothing on GET, and hides the other address" do
      get account_merge_confirmation_path(token: merge.link_token("merged"))

      expect(response.body).to include("old@example.com", "k••@example.com")
      expect(response.body).not_to include("keep@example.com")
      expect(merge.reload.merged_confirmed_at).to be_nil
    end

    it "confirms one account only, and proves its email" do
      post account_merge_confirmation_path(token: merge.link_token("merged"))

      expect(merge.reload).to have_attributes(merged_confirmed_at: be_present, survivor_confirmed_at: nil)
      expect(merged.reload).to be_email_verified
    end

    it "tells the owner when the account can't be saved" do
      merged.update_columns(last_name: "") # rubocop:disable Rails/SkipsModelValidations
      post account_merge_confirmation_path(token: merge.link_token("merged"))
      follow_redirect!

      expect(response.body).to include("Weave could not confirm this account")
      expect(merge.reload.merged_confirmed_at).to be_nil
    end

    it "lets the owner stop the merge, also after a confirmation" do
      token = merge.link_token("survivor")
      post account_merge_confirmation_path(token:)
      delete account_merge_confirmation_path(token:)

      expect(merge.reload).to be_declined
      get account_merge_confirmation_path(token:)
      expect(response.body).to include("This merge was stopped")
    end

    it "records who stopped the merge" do
      delete account_merge_confirmation_path(token: merge.link_token("merged"))
      sign_in_via_magic_link(admin)
      get admin_account_merge_path(merge)
      expect(response.body).to include("The owner of the duplicate account")

      other = create(:account_merge, survivor:, merged_user: merged)
      patch cancel_admin_account_merge_path(other)
      expect(other.reload).to have_attributes(status: "cancelled", summary: { "closed_by" => admin.p_id })
    end

    it "refuses a bad link, an expired one, and one sent to an old address" do
      token = merge.link_token("merged")
      merged.update!(email: "new@example.com")
      get account_merge_confirmation_path(token:)
      expect(response).to have_http_status(:not_found)

      post account_merge_confirmation_path(token: "nope")
      expect(response).to have_http_status(:not_found)

      token = merge.link_token("survivor")
      travel(8.days) { post account_merge_confirmation_path(token:) }
      expect(merge.reload.survivor_confirmed_at).to be_nil
    end
  end
end
