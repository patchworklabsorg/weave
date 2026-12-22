# frozen_string_literal: true

require "rails_helper"

# Groups inside groups, from the admin panel (superadmins) and from the group
# pages (managers, between their own teams). See GroupNestingPolicy.
RSpec.describe "Group nestings", type: :request do
  include ActiveJob::TestHelper

  let(:manager) { create(:user, :verified) }
  let(:designer) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:design) { create(:group, :team, name: "Design") }
  let(:product) { create(:group, :team, name: "Product") }
  let(:figma) { create(:group, name: "Figma Users") }

  def nest(child, parent) = GroupNesting.create!(child_group: child, parent_group: parent)

  def sign_in_superadmin = sign_in_via_magic_link(create(:user, :superadmin, :verified))

  def manage(*groups) = groups.each { |group| create(:group_membership, group:, user: manager, role: "manager") }

  before { Flipper.enable(:group_nesting) }

  describe "as a superadmin" do
    before { sign_in_superadmin }

    it "puts a group inside another, moves it and takes it out" do
      brand = create(:group, :team, name: "Brand")

      post admin_group_nestings_path(product), params: { child_id: design.public_id }
      expect(response).to redirect_to(admin_group_path(product, anchor: "nestings"))
      nesting = GroupNesting.sole
      expect(nesting).to have_attributes(child_group: design, parent_group: product, created_by: have_attributes(superadmin?: true))

      patch admin_group_nesting_path(product, nesting), params: { parent_id: brand.public_id }
      expect(design.parent_groups).to contain_exactly(brand)

      delete admin_group_nesting_path(brand, GroupNesting.sole)
      expect(GroupNesting.count).to eq(0)
    end

    it "keeps the old place when a move breaks a rule, and says why" do
      nesting = nest(figma, create(:group))

      patch admin_group_nesting_path(nesting.parent_group, nesting), params: { parent_id: product.public_id }

      expect(flash[:alert]).to eq("An access group can't go inside a team")
      expect(GroupNesting.sole).to eq(nesting)
    end

    it "refuses a cycle with a message" do
      nest(design, product)

      post admin_group_nestings_path(design), params: { child_id: product.public_id }

      expect(flash[:alert]).to eq("A group can't be inside itself.")
    end

    it "changes nothing when the group was already moved or taken out" do
      nesting = nest(design, product)
      nesting.destroy!

      patch admin_group_nesting_path(product, nesting), params: { parent_id: create(:group, :team).public_id }

      expect(response).to have_http_status(:not_found)
      expect(GroupNesting.count).to eq(0)
    end

    it "lists a person whose own membership ended but who is in through another group" do
      nest(design, product)
      create(:group_membership, group: design, user: designer)
      create(:group_membership, group: product, user: designer).update_column(:expires_at, 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations

      get admin_group_path(product)

      expect(response.body).to include("Through other groups", designer.email)
    end

    it "adds nothing with the flag off, but still takes a group out" do
      nesting = nest(design, product)
      Flipper.disable(:group_nesting)

      expect { post admin_group_nestings_path(figma), params: { child_id: design.public_id } }.not_to change(GroupNesting, :count)
      expect(flash[:alert]).to eq("Putting groups inside groups is turned off.")
      delete admin_group_nesting_path(product, nesting)
      expect(GroupNesting.count).to eq(0)
    end

    it "shows who is in the group through which group" do
      nest(design, product)
      nest(product, figma)
      create(:group_membership, group: design, user: designer)
      create(:group_membership, group: design, user: create(:user, :verified))
      figma.update!(waives_code_of_conduct: true)

      get admin_group_path(figma)
      expect(response.body).to include("Through other groups", designer.email, "Design, inside Product")
      expect(response.body).to include("reach its own members only")

      get admin_group_path(design)
      expect(response.body).to include("of Figma Users do not reach the members of Design")
      expect(response.body).not_to include("Through other groups")
    end
  end

  it "is closed to a plain admin, who sees no controls on the admin page even for their own teams" do
    manager.update!(role: "admin")
    manage(design, product)
    sign_in_via_magic_link(manager)

    get admin_group_path(product)
    expect(response.body).not_to include("Put inside")

    post admin_group_nestings_path(product), params: { child_id: design.public_id }

    expect(response).to redirect_to(admin_groups_path)
    expect(GroupNesting.count).to eq(0)
  end

  describe "as a group manager" do
    before { sign_in_via_magic_link(manager) }

    it "puts one of their teams inside another, and sees only the choices they may make" do
      manage(design, product)
      create(:group, :team, name: "Secret Team")

      get group_path(product)
      expect(response.body).to include(design.public_id)
      expect(response.body).not_to include("Secret Team")

      post group_nestings_path(product), params: { child_id: design.public_id }
      expect(design.parent_groups).to contain_exactly(product)
    end

    it "needs to manage both groups and every group inside the child" do
      manage(product)
      expect { post group_nestings_path(product), params: { child_id: design.public_id } }.not_to change(GroupNesting, :count)

      manage(design)
      nest(create(:group, :team), design)
      expect { post group_nestings_path(product), params: { child_id: design.public_id } }.not_to change(GroupNesting, :count)
    end

    it "moves their team and takes it out" do
      brand = create(:group, :team, name: "Brand")
      manage(design, product, brand)

      patch group_nesting_path(product, nest(design, product)), params: { parent_id: brand.public_id }
      expect(design.parent_groups).to contain_exactly(brand)

      delete group_nesting_path(brand, GroupNesting.sole)
      expect(GroupNesting.count).to eq(0)
    end

    it "shows the page of a team that holds one group and is inside another" do
      manage(design, product)
      nest(design, product)
      nest(product, figma)

      get group_path(product)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Take out", "This group is inside", "Figma Users")
    end

    it "changes nothing with the flag off" do
      manage(design, product)
      nesting = nest(design, product)
      Flipper.disable(:group_nesting)

      post group_nestings_path(design), params: { child_id: create(:group, :team).public_id }
      patch group_nesting_path(product, nesting), params: { parent_id: design.public_id }
      delete group_nesting_path(product, nesting)

      expect(GroupNesting.sole).to eq(nesting)
    end

    it "can't take out a team that holds a group they don't manage" do
      manage(design, product)
      nesting = nest(design, product)
      nest(create(:group, :team), design)

      delete group_nesting_path(product, nesting)

      expect(GroupNesting.exists?(nesting.id)).to be(true)
    end

    it "never changes what is inside an access group" do
      manage(design, figma)
      expect { post group_nestings_path(figma), params: { child_id: design.public_id } }.not_to change(GroupNesting, :count)

      nesting = nest(design, figma)
      delete group_nesting_path(figma, nesting)
      expect(GroupNesting.exists?(nesting.id)).to be(true)
    end

    it "can't move a team into a group they don't manage" do
      manage(design, product)
      nesting = nest(design, product)

      patch group_nesting_path(product, nesting), params: { parent_id: create(:group, :team).public_id }

      expect(GroupNesting.sole).to eq(nesting)
    end
  end

  it "is closed to an admin who impersonates a manager" do
    manage(design, product)
    sign_in_superadmin
    post impersonate_admin_user_path(manager)

    post group_nestings_path(product), params: { child_id: design.public_id }

    expect(flash[:alert]).to eq("You can't change groups while impersonating a user.")
    expect(GroupNesting.count).to eq(0)
  end

  # CUJ 2 of docs/designs/nested-groups.md.
  it "keeps app sessions through a reorg that keeps the access" do
    app = create(:oauth_application, access_policy: "restricted")
    create(:application_access_grant, application: app, grantee: figma)
    brand = create(:group, :team, name: "Brand")
    nesting = nest(design, product)
    nest(product, figma)
    nest(brand, figma)
    create(:group_membership, group: design, user: designer)
    sign_in_superadmin

    token = Doorkeeper::AccessToken.create!(application: app, resource_owner_id: designer.id, scopes: "openid", expires_in: 1.hour)

    perform_enqueued_jobs(only: RevokeLostAppAccessJob) do
      patch admin_group_nesting_path(product, nesting), params: { parent_id: brand.public_id }
    end

    expect(token.reload).not_to be_revoked
    expect(AppAccess.explain(designer, app).to_s).to eq("Member of Figma Users")
  end
end
