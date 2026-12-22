# frozen_string_literal: true

require "rails_helper"

# The admin panel policies (app/policies/admin).
RSpec.describe "Admin policies" do # rubocop:disable RSpec/DescribeClass
  let(:tiers) do
    { user: create(:user), admin: create(:user, :admin), superadmin: create(:user, :superadmin), owner: create(:user, :owner) }
  end

  # The tiers that a query allows, for one record.
  def allowed(policy, record, query)
    tiers.select { |_, user| policy.new(user, record).public_send(query) }.keys
  end

  ADMINS = %i[admin superadmin owner].freeze # rubocop:disable Lint/ConstantDefinitionInBlock, RSpec/LeakyConstantDeclaration
  SUPERADMINS = %i[superadmin owner].freeze # rubocop:disable Lint/ConstantDefinitionInBlock, RSpec/LeakyConstantDeclaration

  it "refuses a member and nobody at all, whatever the policy" do
    Rails.root.glob("app/policies/admin/**/*_policy.rb").each do |path|
      policy = path.relative_path_from(Rails.root.join("app/policies")).to_s.delete_suffix(".rb").camelize.constantize
      queries = policy.public_instance_methods.select { |name| name.end_with?("?") } - Object.instance_methods - [:assign_role?]
      record = policy == Admin::KnotChangeRequestPolicy ? KnotChangeRequest.new(knot: Knot.new) : create(:user)
      record = GuardianConsent.new(user: record) if policy == Admin::GuardianConsentPolicy
      record = DeletionRequest.new(user: record) if policy == Admin::DeletionRequestPolicy

      [nil, tiers[:user]].each do |user|
        open = queries.select { |query| policy.new(user, record).public_send(query) }
        expect(open).to be_empty, "#{policy} lets #{user ? 'a member' : 'nobody'} #{open}"
      end
      expect(policy::Scope.new(tiers[:user], User.all).resolve).to be_empty
    end
  end

  describe Admin::UserPolicy do
    # target tier => the tiers that may do it to another account of that tier
    {
      show?: { user: ADMINS, admin: SUPERADMINS, superadmin: [:owner], owner: [:owner] },
      break_glass?: { user: ADMINS, admin: SUPERADMINS, superadmin: [:owner], owner: [:owner] },
      manage?: { user: ADMINS, admin: SUPERADMINS, superadmin: [:owner], owner: [] },
      impersonate?: { user: SUPERADMINS, admin: [], superadmin: [], owner: [] },
      regen_pid?: { user: [:owner], admin: [:owner], superadmin: [:owner], owner: [] }
    }.each do |query, table|
      table.each do |target, expected|
        it "allows #{query} on another #{target} to #{expected.presence&.join(', ') || 'nobody'}" do
          expect(allowed(described_class, create(:user, role: target), query)).to eq(expected)
        end
      end
    end

    it "lets an admin see and manage their own account, but not impersonate it or change its role or password" do
      policy = described_class.new(tiers[:superadmin], tiers[:superadmin])

      expect([policy.show?, policy.manage?]).to all(be(true))
      expect([policy.impersonate?, policy.change_password?, policy.thread_count?, policy.record_guardian_consent?]).to all(be(false))
      expect(policy.assignable_roles).to be_empty
    end

    it "scopes to exactly the users that show? allows, for every role" do
      people = User.roles.keys.flat_map { |role| create_list(:user, 2, role:) }

      people.each do |viewer|
        allowed = people.select { |person| described_class.new(viewer, person).show? }
        expect(described_class::Scope.new(viewer, User).resolve).to match_array(allowed), viewer.role
      end
      expect(described_class::Scope.new(nil, User).resolve).to be_empty
    end

    it "refuses impersonation by a locked superadmin" do
      tiers[:superadmin].update!(locked_at: Time.current)

      expect(described_class.new(tiers[:superadmin], tiers[:user]).impersonate?).to be(false)
    end
  end

  it "keeps changes to groups, patches and services for superadmins" do
    { Admin::GroupPolicy => create(:group), Admin::PatchPolicy => create(:patch), Admin::ServicePolicy => create(:service) }.each do |policy, record|
      expect(allowed(policy, record, :show?)).to eq(ADMINS)
      expect(allowed(policy, record, :create?)).to eq(SUPERADMINS)
      expect(allowed(policy, record, :update?)).to eq(SUPERADMINS)
    end
    expect(allowed(Admin::GroupPolicy, create(:group, :system, slug: "system-policy"), :update?)).to be_empty
    expect(allowed(Admin::GroupPolicy, create(:group, :system, slug: "system-grants"), :manage_grants?)).to eq(SUPERADMINS)
    expect(allowed(Admin::PatchPolicy, Patch.new, :remove_role_assignment?)).to eq(ADMINS)
  end

  it "keeps app access for superadmins and app deletion for owners" do
    policy = Admin::OauthApplicationPolicy
    app = Doorkeeper::Application.new

    expect(allowed(policy, app, :update?)).to eq(ADMINS)
    expect(allowed(policy, app, :manage_access?)).to eq(SUPERADMINS)
    expect(allowed(policy, app, :trust_level?)).to eq(SUPERADMINS)
    expect(allowed(policy, app, :regenerate_secret?)).to eq(SUPERADMINS)
    expect(allowed(policy, app, :manage_owners?)).to eq(SUPERADMINS)
    expect(allowed(policy, app, :destroy?)).to eq([:owner])
  end

  it "needs the capability and the admin role for the identity team and board pages" do
    team = create(:user, :identity_team)
    board = create(:user, :admin, is_board: true)
    plain_team = create(:user, identity_team: true)

    expect(Admin::KnotPolicy.new(team, Knot).show?).to be(true)
    expect(Admin::KnotPolicy.new(board, Knot).show?).to be(false)
    expect(Admin::KnotPolicy.new(board, Knot).index?).to be(true)
    expect(Admin::KnotPolicy.new(plain_team, Knot).show?).to be(false)
  end

  it "keeps Blazer, which runs SQL on the whole database, for superadmins and owners" do
    expect(allowed(Admin::PagePolicy, :page, :blazer?)).to eq(%i[superadmin owner])
  end

  it "keeps the break-glass report and deletion requests from an owner without the capability" do
    expect(Admin::PagePolicy.new(create(:user, :admin, is_board: true), :page).break_glass_report?).to be(true)
    expect(allowed(Admin::PagePolicy, :page, :break_glass_report?)).to be_empty
    expect(allowed(Admin::DeletionRequestPolicy, DeletionRequest, :index?)).to be_empty
  end

  it "scopes deletion requests to the identity team, and Knot requests to the people who act on them" do
    DeletionRequest.create!(user: tiers[:user], source: "member")
    asker, signer = create_list(:user, 2, :identity_team)
    request = KnotChanges.request_blacklist(create(:knot, :with_audit), by: asker, blacklisted: true, reason: "Test").request

    expect(Admin::DeletionRequestPolicy::Scope.new(signer, DeletionRequest).resolve.count).to eq(1)
    expect(Admin::DeletionRequestPolicy::Scope.new(tiers[:owner], DeletionRequest).resolve).to be_empty
    [asker, signer].each { |user| expect(Admin::KnotChangeRequestPolicy::Scope.new(user, KnotChangeRequest).resolve).to eq([request]) }
    expect(Admin::KnotChangeRequestPolicy::Scope.new(tiers[:owner], KnotChangeRequest).resolve).to be_empty
  end

  it "keeps account merges to superadmins" do
    merge = create(:account_merge)

    %i[index? show? new? create? complete? cancel?].each { |query| expect(allowed(Admin::AccountMergePolicy, merge, query)).to eq(SUPERADMINS) }
    expect(Admin::AccountMergePolicy::Scope.new(tiers[:admin], AccountMerge).resolve).to be_empty
    expect(Admin::AccountMergePolicy::Scope.new(tiers[:superadmin], AccountMerge).resolve).to eq([merge])
  end
end
