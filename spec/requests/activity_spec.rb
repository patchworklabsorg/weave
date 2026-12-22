# frozen_string_literal: true

require "rails_helper"

# The member's own account history on /activity (see MemberActivity).
RSpec.describe "Account activity", type: :request do
  let(:admin) { create(:user, :admin, :verified, first_name: "Grace", last_name: "Hidden") }
  let(:member) { create(:user, :verified) }

  def titles = Nokogiri::HTML(response.body).css("main .record-title").map { |title| title.text.strip }

  def add_session(**attributes)
    member.user_sessions.create!(session_token: SecureRandom.hex, expiration_at: 1.hour.ago, **attributes)
  end

  it "needs a sign-in" do
    get activity_path
    expect(response).to redirect_to("/login")
  end

  it "shows sign-ins and ended sessions, newest first" do
    add_session(created_at: 3.days.ago, signed_out_at: 1.day.ago, device_info: "Firefox")
    sign_in_via_magic_link(member)

    get activity_path

    expect(titles).to eq(["Signed in", "Session signed out or revoked", "Signed in"])
    expect(response.body).to include("Firefox")
  end

  it "shows an admin change by its fields, without the admin or the reason" do
    AdminActivity.record!(member, :admin_update, by: admin, reason: "Private note", changed_fields: %w[phone_number password_digest])
    sign_in_via_magic_link(member)

    get activity_path

    expect(titles).to include("An admin changed your account")
    expect(response.body).to include("Changed: phone number and password")
    ["Private note", "Hidden", admin.email].each { |text| expect(response.body).not_to include(text) }
  end

  it "shows only the member's own events" do
    AdminActivity.record!(create(:user), :admin_update, by: member, reason: "Theirs", changed_fields: %w[email])
    sign_in_via_magic_link(member)

    get activity_path

    expect(titles).to eq(["Signed in"])
  end

  # Only admins see impersonations (see Impersonation).
  it "leaves impersonations to the admin pages" do
    add_session(created_at: 1.day.ago, impersonated_by: admin, device_info: "Admin laptop")
    sign_in_via_magic_link(member)

    get activity_path

    expect(titles).to eq(["Signed in"])
    expect(response.body).not_to include("Admin laptop")
  end

  it "shows a break-glass open only after the member notice is sent" do
    record = create(:verification, :verified, user: member).break_glass_records.new(user: member, reason: "Fraud report: compare the document.")
    record.save!(validate: false)
    notice = record.decryptions.create!(viewer: admin).notices.create!(recipient: member, recipient_kind: "member", due_at: 1.day.from_now)
    sign_in_via_magic_link(member)

    get activity_path
    expect(titles).to eq(["Signed in"])

    notice.update!(sent_at: Time.current)
    get activity_path
    expect(titles).to include("Your stored ID image was opened")
    expect(response.body).to include("Fraud report: compare the document.")
    expect(response.body).not_to include("Hidden")
  end

  it "is in the takeout file" do
    stub_const("MemberActivity::LIMIT", 1)
    AdminActivity.record!(member, :admin_update, by: admin, reason: "Private note", changed_fields: %w[email])
    add_session(created_at: 1.minute.from_now)

    activity = Takeout.build(member)["categories"]["account_profile"]["data"]["activity"]

    expect(activity.pluck("event")).to eq(["Signed in", "An admin changed your account"])
    expect(activity.last).to include("event" => "An admin changed your account", "detail" => "Changed: email")
  end
end
