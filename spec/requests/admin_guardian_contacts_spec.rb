# frozen_string_literal: true

require "rails_helper"

# The admin tools for the parents of a member under 18.
RSpec.describe "Admin guardian contacts", type: :request do
  include ActiveJob::TestHelper

  let(:admin) { create(:user, :admin, :verified) }
  let(:member) { create(:user, :verified, :minor, first_name: "Ada") }
  let!(:contact) { create(:guardian_contact, :wants_reports, user: member, name: "Grace Hopper", email: "grace@example.org") }

  before do
    create(:guardian_consent, :granted, user: member)
    sign_in_via_magic_link(admin)
  end

  def break_glass! = SensitiveDataAccess.create!(admin:, user: member, reason: "Parent asked for a new address")

  it "shows the choice to every admin, and the name and email only after a reason" do
    get admin_user_path(member)
    expect(response.body).to include("Parents and guardians", "Gets monthly report")
    expect(response.body).not_to include("grace@example.org")
    expect(response.body).not_to include("Grace Hopper (") # the consent's own line

    break_glass!
    get admin_user_path(member)
    expect(response.body).to include("grace@example.org", "Edit name or email")
  end

  it "lists two parents, whoever added them and chose for them" do
    create(:guardian_contact, user: member, added_by: admin)
    create(:guardian_contact, :wants_reports, user: member, added_by: admin, reports_chosen_by: admin)

    get admin_user_path(member)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Parent or guardian 3", "Has not answered", "by #{admin.full_name}")
  end

  it "adds a parent and asks them by email" do
    expect { post admin_user_guardian_contacts_path(member), params: { name: "Alan Turing", email: "alan@example.org" } }
      .to have_enqueued_mail(GuardianContactMailer, :ask)

    added = member.guardian_contacts.find { |other| other.email == "alan@example.org" }
    expect(added).to have_attributes(added_by: admin, reports_state: :unanswered, receives_reports?: false)
  end

  it "says why a parent can't be added" do
    post admin_user_guardian_contacts_path(member), params: { name: "Grace", email: "grace@example.org" }
    expect(flash[:alert]).to include("already on the list")

    post admin_user_guardian_contacts_path(member), params: { name: "", email: admin.email }
    expect(flash[:alert]).to include("Name can't be blank", "belongs to a Weave account")
    expect(member.guardian_contacts.count).to eq(1)
  end

  it "changes an address only after a reason, and asks the new address first" do
    patch admin_user_guardian_contact_path(member, contact), params: { name: "Grace Hopper", email: "new@example.org" }
    expect(contact.reload.email).to eq("grace@example.org")

    break_glass!
    expect { patch admin_user_guardian_contact_path(member, contact), params: { name: "Grace Hopper", email: "new@example.org" } }
      .to have_enqueued_mail(GuardianContactMailer, :ask)
    expect(contact.reload).to have_attributes(email: "new@example.org", confirmed?: false, receives_reports?: false)
  end

  it "keeps the choice when only the name changes" do
    break_glass!
    patch admin_user_guardian_contact_path(member, contact), params: { name: "Grace B. Hopper", email: "grace@example.org" }

    expect(contact.reload).to have_attributes(name: "Grace B. Hopper", reports_state: :on)
  end

  it "stops and starts the report, and records who did it" do
    patch reports_admin_user_guardian_contact_path(member, contact), params: { monthly_reports: "0" }
    expect(contact.reload).to have_attributes(reports_state: :off, reports_chosen_by: admin)

    patch reports_admin_user_guardian_contact_path(member, contact), params: { monthly_reports: "1" }
    expect(contact.reload.reports_state).to eq(:on)
  end

  it "does not start the report for an address nobody confirmed" do
    contact.update!(confirmed_at: nil, monthly_reports: false, reports_chosen_at: nil)

    patch reports_admin_user_guardian_contact_path(member, contact), params: { monthly_reports: "1" }

    expect(flash[:alert]).to include("open the link")
    expect(contact.reload.monthly_reports).to be(false)
  end

  it "asks again only after the cooldown, and removes a parent" do
    contact.update!(confirmed_at: nil, asked_at: 1.minute.ago)
    expect { post ask_admin_user_guardian_contact_path(member, contact) }.not_to have_enqueued_mail(GuardianContactMailer, :ask)

    contact.update!(asked_at: 1.hour.ago)
    expect { post ask_admin_user_guardian_contact_path(member, contact) }.to have_enqueued_mail(GuardianContactMailer, :ask)

    delete admin_user_guardian_contact_path(member, contact)
    expect(member.guardian_contacts.count).to eq(0)
    expect(member.reload.guardian_consent_granted?).to be(true)
  end

  it "refuses an admin for a peer, a contact of another member, and a member" do
    peer = create(:user, :admin, :verified)
    post admin_user_guardian_contacts_path(peer), params: { name: "X", email: "x@example.org" }
    expect(response).to redirect_to(admin_users_path)

    other = create(:user, :verified, :minor)
    delete admin_user_guardian_contact_path(other, contact)
    expect(response).to have_http_status(:not_found)

    reset!
    sign_in_via_magic_link(member)
    delete admin_user_guardian_contact_path(member, contact)
    get admin_guardian_contacts_path
    expect(response).to redirect_to(login_path).or redirect_to(root_path)
    expect(member.guardian_contacts.count).to eq(1)
  end

  it "lists the members under 18 without a parent's name or address" do
    waiting = create(:guardian_consent, :granted).user

    get admin_guardian_contacts_path

    expect(response.body).to include(member.full_name, waiting.full_name)
    expect(response.body).not_to include("grace@example.org")

    get admin_guardian_contacts_path, params: { search: member.p_id }
    expect(response.body).to include(member.full_name)
  end
end
