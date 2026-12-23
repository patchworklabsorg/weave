# frozen_string_literal: true

require "rails_helper"

RSpec.describe DeveloperAppActivity, :versioning do
  let(:owner) { create(:user, :verified, first_name: "Ada", last_name: "Owner") }
  let(:member) { create(:user, :verified, first_name: "Grace", last_name: "Helper") }
  let(:admin) { create(:user, :superadmin, first_name: "Hidden", last_name: "Admin") }

  def as(user, &) = PaperTrail.request(whodunnit: user.id.to_s, &)

  def log(application) = described_class.new(application).entries.reverse.map { |entry| "#{entry.actor} #{entry.text}" }

  it "tells what each person did, in order, and does not name an admin" do # rubocop:disable RSpec/ExampleLength
    app = nil
    as(owner) do
      app = DeveloperApps.create(owner:, attributes: { name: "Kite", redirect_uri: "https://a.example.com", scopes: %w[openid profile] })
      DeveloperApps.update(app, attributes: { name: "Kite 2", redirect_uri: "https://a.example.com", scopes: %w[profile email] })
      DeveloperApps.rotate_secret!(app)
      DeveloperAppInvitations.invite!(app, email: member.email, by: owner)
    end
    as(member) { DeveloperAppInvitations.accept!(app.collaborators.sole, user: member) }
    as(admin) { app.update!(scopes: "profile email slack", access_policy: "restricted") }
    as(member) { DeveloperApps.revoke_authorizations!(app) }
    as(owner) { DeveloperAppInvitations.end!(app.collaborators.sole) }

    expect(log(app.reload)).to eq([
                                    "Ada Owner made the app",
                                    "Ada Owner changed the name and the scopes (added email, removed openid)",
                                    "Ada Owner regenerated the client secret",
                                    "Ada Owner invited #{member.email}",
                                    "Grace Helper accepted the invitation to #{member.email}",
                                    "A Weave admin changed the scopes (added slack) and the admin settings",
                                    "Grace Helper revoked all authorizations",
                                    "Ada Owner removed #{member.email}"
                                  ])
  end

  it "keeps the names of a collaborator who left and was invited again" do # rubocop:disable RSpec/ExampleLength
    app = create(:developer_app, owner:)
    invitation = DeveloperAppInvitations.invite!(app, email: member.email, by: owner)
    as(member) do
      DeveloperAppInvitations.accept!(invitation, user: member)
      DeveloperApps.rotate_secret!(app)
      DeveloperAppInvitations.end!(invitation)
    end
    PaperTrail.request(enabled: false) { invitation.update!(invited_at: 2.hours.ago) }
    DeveloperAppInvitations.invite!(app, email: member.email, by: owner)
    as(member) { DeveloperAppInvitations.decline!(invitation.reload) }

    expect(log(app.reload).last(6)).to eq([
                                            "Ada Owner invited #{member.email}",
                                            "Grace Helper accepted the invitation to #{member.email}",
                                            "Grace Helper regenerated the client secret",
                                            "Grace Helper left the app",
                                            "Ada Owner invited #{member.email} again",
                                            "Grace Helper declined the invitation to #{member.email}"
                                          ])
  end

  it "names the account that stays for what a merged account did" do
    app = as(member) { DeveloperApps.create(owner: member, attributes: { name: "Kite", redirect_uri: "https://a.example.com", scopes: %w[openid] }) }
    merge = create(:account_merge, :confirmed, survivor: owner, merged_user: member, requested_by: admin)
    expect(AccountMerges.complete(merge, by: admin)).to be_success

    expect(log(app.reload)).to eq(["Ada Owner made the app"])
  end

  it "shows only the address of a person who declined and was never a collaborator" do
    app = create(:developer_app, owner:)
    invitation = DeveloperAppInvitations.invite!(app, email: member.email, by: owner)
    as(member) { DeveloperAppInvitations.decline!(invitation) }

    expect(log(app).last).to eq("#{member.email} declined the invitation to #{member.email}")
  end

  it "never stores the secret or the invited address in a version" do
    app = DeveloperApps.create(owner:, attributes: { name: "Kite", redirect_uri: "https://a.example.com", scopes: %w[openid] })
    DeveloperApps.rotate_secret!(app)
    DeveloperApps.revoke_authorizations!(app)
    collaborator = DeveloperAppInvitations.invite!(app, email: "stranger@example.com", by: owner)
    DeveloperAppInvitations.end!(collaborator)

    stored = PaperTrail::Version.where(item_type: %w[Doorkeeper::Application DeveloperAppCollaborator]).pluck(:object).join
    expect(stored).to include("Kite")
    expect(stored).not_to include("secret")
    expect(stored).not_to include("stranger@example.com")
    expect(stored).not_to include("invited_by_id")
  end
end
