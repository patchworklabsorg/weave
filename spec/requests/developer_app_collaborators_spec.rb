# frozen_string_literal: true

require "rails_helper"

# The invitation lifecycle of an app's collaborators (see
# DeveloperAppInvitations).
RSpec.describe "Developer app collaborators", type: :request do
  include ActiveJob::TestHelper

  let(:owner) { create(:user, :verified, first_name: "Ada", last_name: "Owner", developer_mode: true) }
  let(:kite) { create(:developer_app, name: "Kite", owner:) }
  let(:invitee) { create(:user, :verified, email: "grace@example.com") }

  def invite(email) = post(developer_app_collaborators_path(kite), params: { collaborator: { email: } })

  it "goes from an invitation to a collaborator who leaves" do # rubocop:disable RSpec/ExampleLength, RSpec/MultipleExpectations
    sign_in_via_magic_link(owner)
    perform_enqueued_jobs { invite(" Grace@Example.com ") }
    invitation = kite.collaborators.sole
    expect(invitation).to have_attributes(email: "grace@example.com", user: nil, invited_by: owner, status: "pending")
    mail = ActionMailer::Base.deliveries.last
    expect(mail.to).to eq(["grace@example.com"])
    expect(mail.subject).to include("Ada Owner invites you to manage Kite")

    sign_in_via_magic_link(invitee)
    get developer_apps_path
    expect(response.body).to include("Kite", "Ada Owner")
    patch accept_developer_invitation_path(invitation)
    expect(response).to redirect_to(developer_app_path(kite))
    expect(invitation.reload).to have_attributes(status: "accepted", user: invitee)
    expect(invitee.reload.developer_mode).to be(true)
    get developer_app_path(kite)
    expect(response).to have_http_status(:ok)

    delete developer_app_collaborator_path(kite, invitation)
    expect(response).to redirect_to(developer_apps_path)
    expect(invitation.reload.status).to eq("removed")
    get developer_app_path(kite)
    expect(response).to have_http_status(:not_found)
  end

  it "shows an invitation only to a member who confirmed the address" do
    invitation = create(:developer_app_collaborator, application: kite, email: "side@example.com")
    address = create(:email_address, user: invitee, email: "side@example.com", confirmed_at: nil)
    sign_in_via_magic_link(invitee)

    patch accept_developer_invitation_path(invitation)
    expect(response).to have_http_status(:not_found)
    expect(invitation.reload).to be_pending

    address.update!(confirmed_at: Time.current)
    patch accept_developer_invitation_path(invitation)
    expect(invitation.reload.user).to eq(invitee)
  end

  it "lets a member decline, and the owner invite them again after an hour" do
    invitation = create(:developer_app_collaborator, application: kite, email: invitee.email, invited_at: 30.minutes.ago)
    sign_in_via_magic_link(invitee)
    patch decline_developer_invitation_path(invitation)
    expect(invitation.reload).to be_declined

    sign_in_via_magic_link(owner)
    invite(invitee.email)
    expect(flash[:alert]).to include("Try again in an hour")

    travel(31.minutes) { invite(invitee.email) }
    expect(invitation.reload).to be_pending
    expect(kite.collaborators.count).to eq(1)
  end

  it "clears the account when a removed collaborator is invited again" do
    collaborator = create(:developer_app_collaborator, :accepted, application: kite)
    member = collaborator.user
    sign_in_via_magic_link(owner)
    delete developer_app_collaborator_path(kite, collaborator)
    expect(flash[:notice]).to include("Regenerate the client secret")

    invite(member.email)
    expect(collaborator.reload).to have_attributes(status: "pending", user: nil, accepted_at: nil)
    expect(kite.developed_by?(member)).to be(false)
  end

  it "lets the owner cancel an invitation, which then can't be accepted" do
    invitation = create(:developer_app_collaborator, application: kite, email: invitee.email)
    sign_in_via_magic_link(owner)
    delete developer_app_collaborator_path(kite, invitation)
    expect(invitation.reload).to be_cancelled

    delete developer_app_collaborator_path(kite, invitation)
    expect(flash[:alert]).to include("answered or changed already")

    sign_in_via_magic_link(invitee)
    patch accept_developer_invitation_path(invitation)
    expect(response).to have_http_status(:not_found)
  end

  it "does not let a collaborator remove another one" do
    other = create(:developer_app_collaborator, :accepted, application: kite)
    sign_in_via_magic_link(create(:developer_app_collaborator, :accepted, application: kite).user)
    delete developer_app_collaborator_path(kite, other)

    expect(flash[:alert]).to eq("You are not allowed to do that.")
    expect(other.reload).to be_accepted
  end

  it "refuses the owner, a second invitation, a bad address, and too many", :versioning do # rubocop:disable RSpec/ExampleLength
    sign_in_via_magic_link(owner)
    { owner.email => "own this app", "not an email" => "Email", "" => "Email" }.each do |email, message|
      invite(email)
      expect(flash[:alert]).to include(message)
    end

    invite("one@example.com")
    invite("one@example.com")
    expect(flash[:alert]).to include("invited already")

    stub_const("DeveloperAppInvitations::MAX_COLLABORATORS", 1)
    invite("two@example.com")
    expect(flash[:alert]).to include("at most 1 collaborators")

    stub_const("DeveloperAppInvitations::MAX_COLLABORATORS", 20)
    stub_const("DeveloperAppInvitations::MAX_PER_DAY", 1)
    invite("two@example.com")
    expect(flash[:alert]).to include("too many invitations today")
    expect(kite.collaborators.pluck(:email)).to eq(["one@example.com"])
  end

  it "keeps one collaboration for a member with two invited addresses" do
    create(:developer_app_collaborator, :accepted, application: kite, user: invitee)
    create(:email_address, user: invitee, email: "side@example.com", confirmed_at: Time.current)
    second = create(:developer_app_collaborator, application: kite, email: "side@example.com")
    sign_in_via_magic_link(invitee)
    patch accept_developer_invitation_path(second)

    expect(flash[:alert]).to include("You manage Kite already")
    expect(second.reload).to be_pending
  end

  it "refuses to accept when an admin took the app over" do
    invitation = create(:developer_app_collaborator, application: kite, email: invitee.email)
    kite.update!(trust_level: "internal")
    sign_in_via_magic_link(invitee)
    patch accept_developer_invitation_path(invitation)

    expect(flash[:alert]).to include("no longer takes collaborators")
    expect(invitation.reload).to be_pending
  end
end
