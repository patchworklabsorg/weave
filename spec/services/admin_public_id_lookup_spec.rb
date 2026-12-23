# frozen_string_literal: true

require "rails_helper"

# The page behind a pasted public id, for the ⌘K command bar. The request side
# (each result opens) is in spec/requests/admin_search_spec.rb.
RSpec.describe AdminPublicIdLookup do
  let(:admin) { create(:user, :admin, :verified) }
  let(:verifier) { create(:user, :identity_team, :verified) }
  let(:member) { create(:user, :verified, first_name: "Ada", last_name: "Lovelace") }
  let(:routes) { Rails.application.routes.url_helpers }

  def find(record, as: admin, **) = described_class.new(as, **).find(record.public_id)

  describe "the prefix map" do
    # Models outside app/models get their prefix in an initializer.
    let(:prefixes) do
      Rails.application.eager_load!
      ActiveRecord::Base.descendants
                        .select { |model| model.name && model.respond_to?(:configured_public_id_prefix) && model.configured_public_id_prefix }
                        .to_h { |model| [model.name, model.configured_public_id_prefix] }
    end

    it "covers every model with a public id, or says why not" do
      missing = prefixes.values.uniq - described_class::RECORDS.keys - described_class::WITHOUT_PAGE.keys
      expect(missing).to be_empty, "add to AdminPublicIdLookup::RECORDS or WITHOUT_PAGE: #{missing.join(', ')}"
    end

    it "names the right model, association and page for each prefix" do
      described_class::RECORDS.each do |prefix, entry|
        expect(prefixes[entry.model]).to eq(prefix), "#{prefix} is not the prefix of #{entry.model}"
        expect(described_class.private_method_defined?(:"#{entry.page}_page")).to be(true), "no page method for #{prefix}"
        next if entry.subject.is_a?(Proc) || entry.subject == :itself

        expect(entry.model.constantize.reflect_on_association(entry.subject)).to be_present, "#{entry.model} has no #{entry.subject}"
      end
    end
  end

  it "finds nothing for other text, an unknown prefix or a hash that does not decode" do
    ["ada", "", nil, "nope_k5qx9z12", "usr_", "usr_!!", "usr_#{member.id}", "grp_#{member.hashid}"].each do |text|
      expect(described_class.new(admin).find(text)).to be_nil, text.inspect
    end
  end

  it "ignores case and spaces around the id" do
    expect(described_class.new(admin).find(" #{member.public_id.upcase} ")).to have_attributes(record: member)
  end

  it "leads from a record without a page to the page of the record it belongs to" do
    application = Doorkeeper::Application.create!(name: "Adagio", redirect_uri: "https://adagio.example.com/cb", scopes: "profile")
    role = ApplicationRole.create!(application:, key: "reviewer", name: "Reviewer")
    assignment = ApplicationRoleAssignment.create!(role:, assignee: member)
    patch_role = PatchRole.create!(patch: create(:patch), key: "app:reviewer", name: "Reviewer")
    patch_assignment = PatchRoleAssignment.create!(role: patch_role, assignee: member)
    membership = create(:group_membership)
    call = RevokerCall.start_test(create(:application_revoker, application:), admin)
    nesting = GroupNesting.create!(child_group: create(:group), parent_group: create(:group))

    expect(find(assignment)).to have_attributes(name: "Adagio", path: routes.admin_oauth_application_path(application))
    expect(find(call)).to have_attributes(path: routes.admin_oauth_application_revoker_path(application))
    expect(find(patch_assignment)).to have_attributes(path: routes.admin_patch_path(patch_role.patch))
    expect(find(membership)).to have_attributes(path: routes.admin_group_path(membership.group))
    expect(find(nesting)).to have_attributes(path: routes.admin_group_path(nesting.parent_group))
    expect(find(create(:guardian_consent, user: member))).to have_attributes(noun: "Guardian consent", path: routes.admin_user_path(member))
  end

  it "leads from a permission to the group it is on" do
    grant = create(:group_grant)
    expect(find(grant)).to have_attributes(path: routes.admin_group_path(grant.group))
  end

  it "leads from an app owner to the app" do
    application = Doorkeeper::Application.create!(name: "Adagio", redirect_uri: "https://adagio.example.com/cb", scopes: "profile")
    expect(find(AppOwner.create!(application:, user: member))).to have_attributes(path: routes.admin_oauth_application_path(application))
  end

  it "leads from an app collaborator to the app" do
    collaborator = create(:developer_app_collaborator)
    expect(find(collaborator)).to have_attributes(path: routes.admin_oauth_application_path(collaborator.application))
  end

  it "follows the user page rule for a user and everything on their page" do
    peer = create(:user, :admin, :verified)
    impersonation = Impersonation.create!(admin: create(:user, :owner), user: peer, started_at: Time.current)

    expect(find(peer)).to be_nil
    expect(find(impersonation)).to be_nil
    expect(find(peer, as: create(:user, :superadmin))).to be_present
  end

  it "never leads to the viewer's own Thread Count" do
    expect(find(create(:thread_count_entry, user: member))).to have_attributes(path: routes.admin_user_thread_count_path(member))
    expect(find(create(:thread_count_entry, user: admin))).to be_nil
  end

  it "gives an account merge to a superadmin only" do
    merge = create(:account_merge)

    expect(find(merge)).to be_nil
    expect(find(merge, as: create(:user, :superadmin))).to have_attributes(path: routes.admin_account_merge_path(merge))
  end

  it "gives identity records to the identity team only, and never under impersonation" do
    verification = create(:verification, user: member)
    break_glass = create(:break_glass_record, verification:)
    path = routes.identity_verification_path(verification)

    expect([find(verification), find(break_glass)]).to eq([nil, nil])
    expect(find(verification, as: verifier)).to have_attributes(name: "Ada Lovelace", path:)
    expect(find(break_glass, as: verifier)).to have_attributes(path:)
    expect(find(verification, as: verifier, impersonating: true)).to be_nil
  end

  it "says that the account is deleted when it is" do
    expect(find(create(:knot, :detached), as: verifier)).to have_attributes(name: "a deleted account")
  end

  it "gives governance records to the people who can open governance" do
    proposal = create(:identity_governance_proposal)
    event = IdentityGovernanceEvent.record!("proposed", actor: proposal.proposed_by, subject: proposal.subject, proposal:)

    expect([find(proposal), find(event)]).to eq([nil, nil])
    expect(find(proposal, as: create(:user, :owner))).to have_attributes(path: routes.identity_governance_proposal_path(proposal))
    expect(find(event, as: create(:user, :owner))).to have_attributes(path: routes.identity_governance_path)
  end

  it "finds nothing for a person without the admin role" do
    expect(find(member, as: member)).to be_nil
    expect(described_class.new(nil).find(member.public_id)).to be_nil
  end
end
