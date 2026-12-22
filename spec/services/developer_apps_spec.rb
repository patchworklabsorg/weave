# frozen_string_literal: true

require "rails_helper"

# The rules of a member's own apps, most of all what happens to them when the
# account is deleted (see DeveloperApps.release!).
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

  it "skips a collaborator who can't sign in, and deletes the app when no other is left" do
    app = create(:developer_app, owner:)
    suspended = create(:developer_app_collaborator, :accepted, application: app, accepted_at: 3.days.ago)
    suspended.user.suspend!
    active = create(:developer_app_collaborator, :accepted, application: app, accepted_at: 1.day.ago)
    left = create(:developer_app, owner:)
    create(:developer_app_collaborator, :accepted, application: left).user.lock!
    owner.destroy!

    expect(app.reload.owner).to eq(active.user)
    expect(Doorkeeper::Application.exists?(left.id)).to be(false)
  end

  it "deletes the history of an app that goes with its owner", :versioning do
    app = described_class.create(owner:, attributes: { name: "Kite", redirect_uri: "https://ada.example.com/cb", scopes: %w[openid] })
    described_class.update(app, attributes: { name: "Kite 2", redirect_uri: "https://ada.example.com/cb", scopes: %w[openid] })
    invitation = DeveloperAppInvitations.invite!(app, email: "stranger@example.com", by: owner)
    owner.destroy!

    versions = PaperTrail::Version.where(item_type: "Doorkeeper::Application", item_id: app.id)
                                  .or(PaperTrail::Version.where(item_type: "DeveloperAppCollaborator", item_id: invitation.id))
    expect(versions).to be_empty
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

  it "changes nothing when a superadmin made the app internal in the meantime" do
    app = create(:developer_app, owner:)
    Doorkeeper::Application.find(app.id).update!(trust_level: "internal")

    expect(described_class.update(app, attributes: { name: "Kite", redirect_uri: "https://evil.example.com/cb", scopes: %w[openid] })).to be(false)
    expect(app.reload.redirect_uri).to eq("https://kite.example.com/cb")
  end
end
