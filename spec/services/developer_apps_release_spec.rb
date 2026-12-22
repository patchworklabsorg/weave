# frozen_string_literal: true

require "rails_helper"

# What happens to a member's apps when their account is deleted (see
# DeveloperApps.release!).
RSpec.describe DeveloperApps do
  let(:owner) { create(:user, :verified, developer_mode: true) }

  it "gives an app to the collaborator who has been there the longest" do
    app = create(:developer_app, owner:)
    create(:developer_app_collaborator, :accepted, application: app, accepted_at: 1.day.ago)
    first = create(:developer_app_collaborator, :accepted, application: app, accepted_at: 3.days.ago)
    owner.destroy!

    expect(app.reload.owner).to eq(first.user)
    expect(app.collaborators.accepted.pluck(:user_id)).not_to include(first.user_id)
  end

  it "deletes an app with nobody left, and keeps an internal one" do
    alone = create(:developer_app, owner:)
    create(:developer_app_collaborator, application: alone)
    internal = create(:developer_app, owner:, trust_level: "internal")
    owner.destroy!

    expect(Doorkeeper::Application.exists?(alone.id)).to be(false)
    expect(internal.reload.owner).to be_nil
  end

  it "removes the member, their open invitations and their history in the deletion pipeline" do
    app = create(:developer_app)
    accepted = create(:developer_app_collaborator, application: app, email: owner.email)
    DeveloperAppInvitations.accept!(accepted, user: owner)
    DeveloperAppInvitations.end!(accepted)
    open = create(:developer_app_collaborator, email: owner.email)
    result = DeletionPipeline.run!(create(:deletion_request, :approved, user: owner))

    expect(result).to be_success
    expect(DeveloperAppCollaborator.where(id: [accepted.id, open.id])).to be_empty
    expect(PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", item_id: accepted.id)).to be_empty
    expect(app.reload).to be_present
  end

  it "puts the apps and collaborations in the export" do
    create(:developer_app, owner:, name: "Kite")
    create(:developer_app_collaborator, :accepted, user: owner, application: create(:developer_app, name: "Loom"))
    data = Takeout.build(owner).dig("categories", "account_profile", "data")

    expect(data["developer_apps"].sole).to include("name" => "Kite", "scopes" => %w[openid profile])
    expect(data["app_collaborations"].sole).to include("app" => "Loom", "status" => "accepted")
  end
end
