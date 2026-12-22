# frozen_string_literal: true

require "rails_helper"

# Break-glass for a member's sensitive details in the admin panel (see
# SensitiveDataAccess and docs/SENSITIVE_DETAILS.md).
RSpec.describe "Admin access to sensitive member details", type: :request do
  let(:admin) { create(:user, :admin, :verified) }
  let(:member) do
    create(:user, :verified, first_name: "Robin", legal_first_name: "Robertina", phone_number: "8025550123",
                             birthday: Date.current - 16.years)
  end
  let(:reason) { "The member asked for a name change" }
  let(:secrets) { ["Robertina", "8025550123", "Happy Birthday!", "grace@example.org", "Grace Guardian", "203.0.113.77", "fp-secret-1", "44.4759", "Session locations"] }

  before do
    create(:guardian_consent, user: member, guardian_name: "Grace Guardian", guardian_email: "grace@example.org")
    create(:guardian_consent, :granted, user: member, guardian_name: "Grace Guardian", signed_name: "Grace Guardian",
                                        guardian_email: "grace@example.org", status: "revoked")
    # Two sessions, so an N+1 query on the page fails the spec.
    2.times do
      member.user_sessions.create!(session_token: SecureRandom.hex, ip: "203.0.113.77", fingerprint: "fp-secret-1",
                                   latitude: 44.4759, longitude: -73.2121, expiration_at: 1.day.from_now)
    end
    sign_in_via_magic_link(admin)
  end

  def break_glass(user = member, reason: self.reason)
    post admin_user_sensitive_data_accesses_path(user), params: { reason: }
  end

  it "hides every sensitive detail" do
    get admin_user_path(member)

    expect(response.body).to include("Sensitive details are hidden")
    expect(secrets.select { |secret| response.body.include?(secret) }).to be_empty
  end

  it "shows them after the admin gives a reason, and records it" do
    expect { break_glass }.to change(member.sensitive_data_accesses, :count).by(1)
    expect(member.sensitive_data_accesses.last).to have_attributes(admin:, reason:, automatic: false)

    get admin_user_path(member)
    expect(response.body).to include(*secrets)
    expect(response.body).not_to include("Sensitive details are hidden")
  end

  it "hides them again after 24 hours, and from every other admin" do
    break_glass

    travel(25.hours) do
      sign_in_via_magic_link(admin)
      get admin_user_path(member)
      expect(response.body).not_to include("Robertina")
    end

    sign_in_via_magic_link(create(:user, :superadmin, :verified))
    get admin_user_path(member)
    expect(response.body).not_to include("Robertina")
  end

  it "refuses a missing or short reason" do
    ["", "   ", "because"].each do |bad|
      expect { break_glass(reason: bad) }.not_to change(SensitiveDataAccess, :count)
      expect(flash[:alert]).to include("Give a reason")
    end
  end

  it "refuses a user the admin may not view, and a member who is not an admin" do
    owner = create(:user, :owner, :verified)
    expect { break_glass(owner) }.not_to change(SensitiveDataAccess, :count)
    expect(response).to redirect_to(admin_users_path)

    sign_in_via_magic_link(create(:user, :verified))
    expect { break_glass }.not_to change(SensitiveDataAccess, :count)
  end

  it "does not hide the admin's own details" do
    admin.update!(legal_first_name: "Ownlegal")

    get admin_user_path(admin)

    expect(response.body).to include("Ownlegal")
    expect(response.body).not_to include("Sensitive details are hidden")
  end

  describe "the edit form" do
    it "leaves out the hidden fields, and shows them after a break-glass" do
      get edit_admin_user_path(member)
      expect(response.body).not_to include("Robertina")
      %w[legal_first_name legal_last_name phone_number birthday].each { |field| expect(response.body).not_to include("user[#{field}]") }

      break_glass
      get edit_admin_user_path(member)
      expect(response.body).to include("Robertina", "user[birthday]")
    end

    it "saves the other fields without a break-glass" do
      patch admin_user_path(member), params: { reason: "Asked by email", user: { first_name: "Robbie" } }

      expect(member.reload).to have_attributes(first_name: "Robbie", legal_first_name: "Robertina")
    end

    it "refuses a hidden field without a break-glass, and saves nothing" do
      patch admin_user_path(member), params: { reason: "Asked by email", user: { first_name: "Robbie", legal_first_name: "Changed" } }

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("nothing was saved")
      expect(response.body).not_to include("Robertina")
      expect(member.reload).to have_attributes(first_name: "Robin", legal_first_name: "Robertina")
    end
  end

  it "refuses the parts of a birthday without a break-glass" do
    patch admin_user_path(member), params: { reason: "Asked by email", user: { "birthday(1i)" => "1990", "birthday(2i)" => "1", "birthday(3i)" => "1" } }

    expect(response).to have_http_status(:unprocessable_content)
    expect(member.reload.birthday).to eq(Date.current - 16.years)
  end

  it "hides the notes about the guardian" do
    member.guardian_consents.destroy_all
    create(:guardian_consent, :granted, user: member, flags: ["spot_check"], verified_at: Time.current, verification_note: "Called 802-555-0199",
                                        reviewed_at: Time.current, review_note: "Spoke at 802-555-0188")
    get admin_user_path(member)
    expect(response.body).to include("Verified guardian")
    expect(response.body).not_to match(/802-555-01(99|88)/)

    break_glass
    get admin_user_path(member)
    expect(response.body).to include("802-555-0199", "802-555-0188")
  end

  it "turns off hover prefetch, which would record a page nobody opened" do
    get admin_guardian_consents_path

    expect(response.body).to include('<meta name="turbo-prefetch" content="false">')
  end

  it "records the guardian consent queue for each member it shows" do
    members = Array.new(2) { create(:user, :verified, birthday: 15.years.ago) }
    members.each { |user| create(:guardian_consent, :granted, user:, flags: ["spot_check"]) }

    expect { 2.times { get admin_guardian_consents_path } }.to change(SensitiveDataAccess, :count).by(2)

    expect(response).to have_http_status(:ok)
    expect(SensitiveDataAccess.pluck(:user_id, :automatic)).to match_array(members.map { |user| [user.id, true] })
  end

  it "shows admins who looked, and the member only when and why" do
    admin.update!(first_name: "Zebulon", last_name: "Quist")
    break_glass
    get admin_user_path(member)
    list = response.body[/id="sensitive-data-accesses".*?<\/section>/m]
    expect(list).to include("Zebulon Quist", reason)

    sign_in_via_magic_link(member)
    get profile_path
    expect(response.body).to include("Staff access to your details", reason)
    expect(response.body).not_to include("Zebulon")

    export = Takeout.build(member).dig("categories", "account_profile", "data", "staff_access")
    expect(export.sole).to include("reason" => reason)
    expect(export.to_json).not_to include("Zebulon")
  end
end
