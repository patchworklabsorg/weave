# frozen_string_literal: true

require "rails_helper"

# Admin edits to users need a reason, and each one leaves an activity event
# (see AdminActivity) that admins read on /admin/audit_log.
RSpec.describe "Admin activity", type: :request do
  let(:admin) { create(:user, :admin, :verified, first_name: "Grace", last_name: "Admin") }
  let(:owner) { create(:user, :owner, :verified) }
  let(:member) { create(:user, :verified, first_name: "Ada", last_name: "Member") }

  def record!(user, by:, reason: "Asked by email", fields: ["first_name"])
    AdminActivity.record!(user, :admin_update, by:, reason:, changed_fields: fields)
  end

  describe "the reason" do
    it "refuses an edit with a blank reason, and keeps what the admin typed" do
      sign_in_via_magic_link(admin)

      expect { patch admin_user_path(member), params: { user: { first_name: "Changed" }, reason: "  " } }
        .not_to change(PublicActivity::Activity, :count)

      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include(AdminActivity::REASON_REQUIRED, 'value="Changed"')
      expect(member.reload.first_name).to eq("Ada")
    end

    it "refuses a new Weave ID and an exemption without a reason" do
      sign_in_via_magic_link(owner)
      weave_id = member.p_id

      patch regen_pid_admin_user_path(member)
      expect(flash[:alert]).to eq(AdminActivity::REASON_REQUIRED)
      patch code_of_conduct_exemption_admin_user_path(member), params: { exempt: true }
      expect(flash[:alert]).to eq(AdminActivity::REASON_REQUIRED)

      expect(member.reload).to have_attributes(p_id: weave_id, code_of_conduct_exempt: false)
      expect(PublicActivity::Activity.count).to eq(0)
    end
  end

  describe "the event" do
    it "names the admin, the reason and the changed fields, never the values" do
      sign_in_via_magic_link(owner)
      SensitiveDataAccess.create!(user: member, admin: owner, reason: "Correct the phone number")

      patch admin_user_path(member), params: {
        user: { first_name: "Augusta", phone_number: "+18025550123", password: "New-password-9", password_confirmation: "New-password-9" },
        reason: "Asked by email"
      }

      activity = PublicActivity::Activity.sole
      expect(activity).to have_attributes(key: "user.admin_update", trackable: member, owner:)
      expect(activity.parameters["reason"]).to eq("Asked by email")
      expect(activity.parameters["changed_fields"]).to contain_exactly("first_name", "phone_number", "password_digest")
      expect(activity.parameters.to_json).not_to include("Augusta", "5550123", "New-password-9")
    end

    it "is not written when nothing changed" do
      sign_in_via_magic_link(admin)

      expect { patch admin_user_path(member), params: { user: { first_name: "Ada" }, reason: "No change" } }
        .not_to change(PublicActivity::Activity, :count)
      expect(response).to redirect_to(admin_user_path(member))
    end

    it "leaves out the empty fields that the form posts" do
      sign_in_via_magic_link(admin)
      SensitiveDataAccess.create!(user: member, admin:, reason: "Correct the phone number")
      get edit_admin_user_path(member)
      fields = Nokogiri::HTML(response.body).css('form [name^="user["]').to_h do |field|
        value = field.name == "select" ? field.at_css("option[selected]")&.[]("value") : field["value"]
        [field["name"][/\Auser\[(\w+)\]/, 1], value.to_s]
      end
      expect(fields).to include("phone_number" => "", "slack_title" => "")

      patch admin_user_path(member), params: { user: fields, reason: "No change" }
      expect(PublicActivity::Activity.count).to eq(0)

      patch admin_user_path(member), params: { user: fields.merge("first_name" => "Augusta"), reason: "Typo" }
      expect(PublicActivity::Activity.sole.parameters["changed_fields"]).to eq(["first_name"])
    end

    it "is not written when the exemption is already set" do
      member.update!(code_of_conduct_exempt: true)
      sign_in_via_magic_link(owner)

      expect { patch code_of_conduct_exemption_admin_user_path(member), params: { exempt: true, reason: "Again" } }
        .not_to change(PublicActivity::Activity, :count)
    end

    it "undoes the edit when the event can't be written" do
      sign_in_via_magic_link(admin)
      allow(AdminActivity).to receive(:record!).and_raise(ActiveRecord::StatementInvalid)

      expect { patch admin_user_path(member), params: { user: { first_name: "Changed" }, reason: "Asked by email" } }
        .to raise_error(ActiveRecord::StatementInvalid)

      expect(member.reload.first_name).to eq("Ada")
    end

    it "records a new Weave ID and both exemption changes" do
      sign_in_via_magic_link(owner)

      patch regen_pid_admin_user_path(member), params: { reason: "Leaked" }
      member.reload
      patch code_of_conduct_exemption_admin_user_path(member), params: { exempt: true, reason: "Partner staff" }
      patch code_of_conduct_exemption_admin_user_path(member), params: { exempt: false, reason: "Left the partner" }

      expect(PublicActivity::Activity.order(:id).map { |activity| [activity.key, activity.parameters["reason"]] }).to eq(
        [["user.admin_regenerate_weave_id", "Leaked"],
         ["user.admin_grant_code_of_conduct_exemption", "Partner staff"],
         ["user.admin_remove_code_of_conduct_exemption", "Left the partner"]]
      )
    end
  end

  describe "GET /admin/audit_log" do
    it "lists the events with the admin, the user, the fields and the reason" do
      record!(member, by: admin, fields: %w[slack_title manager_id])
      record!(create(:user, first_name: "Linus"), by: owner, reason: "Typo in the name")
      sign_in_via_magic_link(admin)

      get admin_audit_log_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Grace Admin", "Ada Member", "Changed: job title and manager", "Asked by email", "Linus", "Typo in the name")
    end

    it "hides events about users the admin may not view" do
      record!(create(:user, :superadmin), by: owner, reason: "About a superadmin")
      record!(create(:user, :admin), by: owner, reason: "About a peer")
      record!(admin, by: owner, reason: "About themselves")
      sign_in_via_magic_link(admin)

      get admin_audit_log_path

      expect(response.body).to include("About themselves")
      expect(response.body).not_to include("About a superadmin")
      expect(response.body).not_to include("About a peer")
    end

    it "finds events by user, admin and reason" do
      other = create(:user, first_name: "Linus")
      record!(member, by: owner, reason: "Asked by email")
      record!(other, by: admin, reason: "Typo in the name")
      sign_in_via_magic_link(owner)

      { "Ada Member" => "Asked by email", member.email.upcase => "Asked by email", "Grace" => "Typo in the name", "typo" => "Typo in the name" }.each do |term, reason|
        get admin_audit_log_path(search: term)
        expect(["Asked by email", "Typo in the name"].select { |text| response.body.include?(text) }).to eq([reason])
      end
    end

    it "pages through older events" do
      stub_const("Admin::AuditLogsController::PER_PAGE", 2)
      %w[oldest middle newest].each { |reason| record!(member, by: admin, reason: "The #{reason} one") }
      sign_in_via_magic_link(admin)

      get admin_audit_log_path
      expect(response.body).to include("The newest one", "The middle one", "Older changes")
      expect(response.body).not_to include("The oldest one")

      get Nokogiri::HTML(response.body).css("a").find { |link| link.text == "Older changes" }["href"]
      expect(response.body).to include("The oldest one")
      expect(response.body).not_to include("The middle one")
      expect(response.body).not_to include("Older changes")
    end

    it "is closed to a member" do
      sign_in_via_magic_link(member)

      get "/admin/audit_log"

      expect(response).not_to have_http_status(:ok)
    end
  end

  describe "account deletion" do
    it "keeps the events, without the link to the deleted user or admin" do
      about_member = record!(member, by: owner, reason: "About a deleted user")
      by_admin = record!(create(:user), by: admin, reason: "By a deleted admin")
      member.destroy!
      admin.destroy!

      expect(about_member.reload).to have_attributes(trackable_id: nil, trackable_type: nil, owner:)
      expect(by_admin.reload).to have_attributes(owner_id: nil, owner_type: nil)

      sign_in_via_magic_link(owner)
      get admin_audit_log_path
      expect(response.body).to include("Deleted user", "About a deleted user", "Deleted admin", "By a deleted admin")
    end

    it "shows the events about deleted users only to an owner" do
      record!(member, by: owner, reason: "About a deleted user")
      member.destroy!
      sign_in_via_magic_link(create(:user, :superadmin, :verified))

      get admin_audit_log_path

      expect(response).to have_http_status(:ok)
      expect(response.body).not_to include("About a deleted user")
    end
  end

  describe "User.viewable_by" do
    it "matches is_viewable? for every pair of access levels" do
      users = User.roles.keys.flat_map { |role| create_list(:user, 2, role:) }

      users.each do |viewer|
        expect(User.viewable_by(viewer).to_a).to match_array(User.all.select { |user| user.is_viewable?(viewer) })
      end
    end
  end
end
