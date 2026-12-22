# frozen_string_literal: true

require "rails_helper"

RSpec.describe GroupRemovalImpact do
  let(:group) { create(:group, name: "Reviewers") }
  let(:other_group) { create(:group, name: "Others") }
  let(:user) { create(:user, :verified, :accepted_code_of_conduct) }
  let(:krater) { app("Krater") }
  let!(:membership) { create(:group_membership, group:, user:) }

  def app(name, access_policy: "restricted")
    Doorkeeper::Application.create!(name:, redirect_uri: "https://client.example.com/cb", access_policy:)
  end

  def grant(application, grantee) = ApplicationAccessGrant.create!(application:, grantee:)

  def app_role(application, key) = ApplicationRole.create!(application:, key:, name: key.titleize)

  def assign(role, assignee) = role.assignments.create!(assignee:)

  def loss = described_class.new(group, viewer: user).for_user(user.id)

  describe "apps" do
    before { grant(krater, group) }

    it "lists a restricted app that only this group opens" do
      expect(loss.apps).to eq([krater])
    end

    it "lists a restricted app that only a role of this group opens" do
      quilt = app("Quilt")
      assign(app_role(quilt, "viewer"), group)

      expect(loss.apps).to eq([krater, quilt])
    end

    it "leaves out an open app" do
      grant(app("Open", access_policy: "everyone"), group)

      expect(loss.apps).to eq([krater])
    end

    it "leaves out an app the user keeps through a direct grant" do
      grant(krater, user)

      expect(loss.apps).to be_empty
    end

    it "leaves out an app the user keeps through another group" do
      grant(krater, other_group)
      create(:group_membership, group: other_group, user:)

      expect(loss.apps).to be_empty
    end

    it "leaves out an app the user keeps through another role in it" do
      assign(app_role(krater, "admin"), user)

      expect(loss.apps).to be_empty
    end

    it "lists the app when the membership of the other group has expired" do
      grant(krater, other_group)
      create(:group_membership, group: other_group, user:).update_column(:expires_at, 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations

      expect(loss.apps).to eq([krater])
    end

    it "is empty for an expired membership, which grants nothing" do
      membership.update_column(:expires_at, 1.minute.ago) # rubocop:disable Rails/SkipsModelValidations

      expect(loss.apps).to be_empty
    end

    it "agrees with AppAccess after the removal" do
      kept = app("Kept")
      grant(kept, group)
      assign(app_role(kept, "admin"), other_group)
      create(:group_membership, group: other_group, user:)
      before = [krater, kept].select { |application| AppAccess.permitted?(user, application) }
      predicted = loss.apps

      membership.destroy!
      after = [krater, kept].select { |application| AppAccess.permitted?(user.reload, application) }

      expect(before).to eq([krater, kept])
      expect(before - after).to eq(predicted)
    end
  end

  it "lists the app roles that came only through this group, also in an open app" do
    open_app = app("Open", access_policy: "everyone")
    lost = app_role(open_app, "reviewer")
    kept = app_role(open_app, "viewer")
    [lost, kept].each { |role| assign(role, group) }
    assign(kept, user)

    expect(loss).to have_attributes(apps: [], app_roles: [lost])
  end

  it "lists the patch roles that came only through this group" do
    patch = create(:patch, slug: "ganymede", name: "Project Ganymede")
    lost, kept = %w[reviewer viewer].map { |key| patch.roles.create!(key:, name: key.titleize) }
    [lost, kept].each { |role| assign(role, group) }
    assign(kept, other_group)
    create(:group_membership, group: other_group, user:, added_by: create(:user, :superadmin))

    expect(loss.patch_roles).to eq([lost])
  end

  describe "the code of conduct waiver" do
    before { group.update!(waives_code_of_conduct: true) }

    it "is not lost by a user who accepted the code of conduct" do
      expect(loss.code_of_conduct_waiver).to be(false)
    end

    it "is lost by a user who did not, unless another group waives it" do
      user.update!(slack_coc_accepted_at: nil)
      expect(loss.code_of_conduct_waiver).to be(true)

      other_group.update!(waives_code_of_conduct: true)
      create(:group_membership, group: other_group, user:)
      expect(loss.code_of_conduct_waiver).to be(false)
    end
  end

  describe "with groups inside groups" do
    before do
      GroupNesting.create!(child_group: group, parent_group: figma)
      grant(krater, figma)
    end

    def figma = Group.find_or_create_by!(name: "Figma Users", purpose: "access")

    def deleted = described_class.new(group, viewer: user).for_all.map(&:apps)

    it "lists an app that a group above gives" do
      expect(loss.apps).to eq([krater])
      expect(deleted).to eq([[krater]])
    end

    it "leaves it out when another group of the member is inside that group" do
      create(:group_membership, group: other_group, user:)
      GroupNesting.create!(child_group: other_group, parent_group: figma)

      expect(loss.apps).to be_empty
      expect(deleted).to eq([[]])
    end

    it "keeps the way through a group inside this one, until this one is deleted" do
      create(:group_membership, group: other_group, user:)
      GroupNesting.create!(child_group: other_group, parent_group: group)

      expect(loss.apps).to be_empty
      expect(deleted).to eq([[krater]])
    end

    it "counts the members of a group inside this one for a delete" do
      create(:group_membership, group: other_group, user: create(:user, :verified))
      GroupNesting.create!(child_group: other_group, parent_group: group)

      expect(deleted).to eq([[krater], [krater]])
    end
  end

  it "runs the same number of queries for any number of members" do
    grant(krater, group)
    count = lambda do
      queries = 0
      ActiveSupport::Notifications.subscribed(->(*) { queries += 1 }, "sql.active_record") { described_class.new(Group.find(group.id), viewer: user).for_all }
      queries
    end
    one = count.call
    create_list(:user, 3, :verified).each { |member| create(:group_membership, group:, user: member) }

    expect(count.call).to eq(one)
  end
end
