# frozen_string_literal: true

require "rails_helper"

# A guardian's own side of the monthly report: the choice on the consent page,
# a second guardian, and the page behind the link in each email.
RSpec.describe "Guardian contacts", type: :request do
  include ActiveJob::TestHelper

  let(:user) { create(:user, :verified, :minor, first_name: "Ada") }
  let(:token) { SecureRandom.urlsafe_base64(32) }

  describe "the consent page" do
    let!(:consent) { create(:guardian_consent, user:, raw_token: token, guardian_email: "grace@example.org") }
    let(:params) { { confirm: "1", signed_name: "Grace Hopper" } }

    it "asks about the report, and does not choose yes for them" do
      get guardian_consent_path(token:)

      expect(response.body).to include("Email me a monthly report about what Ada is doing.", "Add another parent or guardian (optional)")
      box = response.parsed_body.at_css("input[name=monthly_reports]")
      expect(box["checked"]).to be_nil
    end

    it "keeps a yes" do
      post guardian_consent_path(token:), params: params.merge(monthly_reports: "1")

      expect(user.guardian_contacts.sole).to have_attributes(name: "Grace Hopper", email: "grace@example.org", reports_state: :on)
      expect(user.guardian_contacts.sole.receives_reports?).to be(true)
    end

    it "keeps a no when the box is empty" do
      post guardian_consent_path(token:), params: params

      expect(user.guardian_contacts.sole).to have_attributes(reports_state: :off, receives_reports?: false)
    end

    it "emails a second guardian, who gets nothing until they say yes" do
      expect do
        post guardian_consent_path(token:), params: params.merge(other_guardian_name: "Alan Turing", other_guardian_email: "Alan@example.org")
      end.to have_enqueued_mail(GuardianContactMailer, :ask).once

      other = user.guardian_contacts.find { |contact| contact.email == "alan@example.org" }
      expect(other).to have_attributes(name: "Alan Turing", reports_state: :unanswered, receives_reports?: false, confirmed_at: nil)
    end

    it "gives consent only when the second guardian's fields are right" do
      [{ other_guardian_name: "Alan Turing" }, { other_guardian_name: "Alan", other_guardian_email: "nope" },
       { other_guardian_name: "Grace", other_guardian_email: "grace@example.org" },
       { other_guardian_name: "Ada", other_guardian_email: user.email }].each do |other|
        post guardian_consent_path(token:), params: params.merge(other)

        expect(response).to have_http_status(:unprocessable_content), other.inspect
        expect(consent.reload).to be_pending
      end
      expect(GuardianContact.count).to eq(0)
    end
  end

  describe "a guardian who consented before the reports" do
    before { create(:guardian_consent, :granted, user:, raw_token: token, guardian_email: "grace@example.org") }

    it "gets no report until they turn it on from their page" do
      get guardian_consent_path(token:)
      expect(response.body).to include("You do not get a monthly email about what Ada is doing.")
      expect(user.guardian_contacts).to be_empty

      post guardian_reports_path(token:), params: { monthly_reports: "1" }
      follow_redirect!
      expect(response.body).to include("You get a monthly email about what Ada is doing.")

      post guardian_reports_path(token:), params: { monthly_reports: "0" }
      expect(user.guardian_contacts.sole.reports_state).to eq(:off)
    end

    it "can add another guardian later, up to the limit" do
      expect { post guardian_others_path(token:), params: { other_guardian_name: "Alan", other_guardian_email: "alan@example.org" } }
        .to have_enqueued_mail(GuardianContactMailer, :ask)
      expect(response).to redirect_to(guardian_consent_path(token:))

      post guardian_others_path(token:), params: { other_guardian_name: "Alan", other_guardian_email: "alan@example.org" }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.body).to include("already on the list")
      expect(user.guardian_contacts.count).to eq(1)
    end

    it "does not let the member choose for them" do
      sign_in_via_magic_link(user)

      post guardian_reports_path(token:), params: { monthly_reports: "1" }
      post guardian_others_path(token:), params: { other_guardian_name: "Me", other_guardian_email: "me@example.org" }

      expect(user.guardian_contacts).to be_empty
    end
  end

  describe "the link in an email" do
    before { create(:guardian_consent, :granted, user:) }

    let(:contact) { create(:guardian_contact, user:) }
    let(:link) { ReportPreference.for_contact(contact).token }

    it "changes nothing when it is opened" do
      get report_preference_path(token: link)

      expect(response.body).to include("Do you want this email?", "Yes, send me the report", "No, thank you")
      expect(contact.reload).to have_attributes(confirmed_at: nil, monthly_reports: false)
    end

    it "confirms the address with the answer" do
      post report_preference_path(token: link), params: { reports: "1" }
      expect(contact.reload.receives_reports?).to be(true)

      post report_preference_path(token: link), params: { reports: "0" }
      expect(contact.reload.reports_state).to eq(:off)
    end

    it "works from the mail program's own unsubscribe button" do
      contact.update!(confirmed_at: Time.current, monthly_reports: true, reports_chosen_at: Time.current)

      post unsubscribe_report_preference_path(token: link), params: { "List-Unsubscribe" => "One-Click" }

      expect(response).to have_http_status(:ok)
      expect(contact.reload.monthly_reports).to be(false)
    end

    it "stops working when the address changes, and with a changed token" do
      old = link
      contact.update!(email: "new@example.org")

      [old, "#{link}x", "nope"].each do |token|
        post report_preference_path(token:), params: { reports: "1" }
        expect(response).to have_http_status(:not_found)
      end
      expect(contact.reload.monthly_reports).to be(false)
    end

    it "does not let the member turn it on, or anyone after the consent ends" do
      sign_in_via_magic_link(user)
      post report_preference_path(token: link), params: { reports: "1" }
      expect(contact.reload.monthly_reports).to be(false)

      reset!
      user.guardian_consents.sole.record_revoke!
      post report_preference_path(token: link), params: { reports: "1" }
      expect(contact.reload.monthly_reports).to be(false)
    end

    it "keeps a member's own choice" do
      own = ReportPreference.for_user(user, "member").token
      post report_preference_path(token: own), params: { reports: "0" }
      expect(ReportOptOut.out?("member", user:)).to be(true)
      expect(ReportOptOut.out?("reviewer", user:)).to be(false)

      post report_preference_path(token: own), params: { reports: "1" }
      expect(ReportOptOut.count).to eq(0)
    end
  end
end
