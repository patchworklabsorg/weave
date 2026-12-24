# frozen_string_literal: true

require "rails_helper"

# An app writes a monthly report, and Weave finds who gets it and sends it.
RSpec.describe "Monthly reports API", type: :request do
  include ActiveJob::TestHelper

  let(:application) do
    Doorkeeper::Application.create!(name: "Krater", redirect_uri: "https://krater.example.com/auth/callback",
                                    scopes: "openid profile directory reports")
  end
  let(:member) { create(:user, :verified, :accepted_code_of_conduct, :minor, first_name: "Ada") }
  let(:blocks) do
    [{ type: "heading", text: "Glacier Echo" }, { type: "text", text: "Two jobs ran.\n\n<b>Not HTML</b>" },
     { type: "facts", items: [{ label: "Budget used", value: "$1.20 of $5.00" }] },
     { type: "quote", text: "The model works now.", by: "The team, January 12" }, { type: "list", items: ["One", "Two"] },
     { type: "link", text: "Open the project", url: "https://krater.example.com/projects/1" }]
  end
  let(:report) { { kind: "member", reference: "2027-01/member/1", subject: "Your January on Krater", sub: member.p_id, blocks: } }

  before do
    create(:guardian_consent, :granted, user: member)
    allow(MonthlyReports).to receive(:reply_to).and_return("ganymede@example.com")
    deliveries.clear
  end

  def app_token(app = application, scopes: "reports", **)
    Doorkeeper::AccessToken.create!(application: app, scopes:, **).plaintext_token
  end

  def send_report(body = report, token: app_token)
    post api_v1_monthly_reports_path, params: body, as: :json, headers: { "Authorization" => "Bearer #{token}" }
    response.parsed_body
  end

  delegate :deliveries, to: "ActionMailer::Base"

  it "sends the member's report from the program, with a way to stop" do
    perform_enqueued_jobs { expect(send_report).to eq("queued" => 1, "sent" => 0, "skipped" => nil) }

    mail = deliveries.sole
    expect(mail).to have_attributes(to: [member.email], reply_to: ["ganymede@example.com"])
    expect(mail[:from].to_s).to include("Krater <")
    expect(mail["List-Unsubscribe"].to_s).to match(/\A<http.*\/report-preferences\/.+\/unsubscribe>\z/)
    expect(ReportEmail.sole).to have_attributes(status: "sent", content: nil)
  end

  it "draws the blocks in Weave's layout, as text only" do
    perform_enqueued_jobs { send_report }

    mail = deliveries.sole
    html = mail.html_part.body.to_s
    expect(html).to include("Glacier Echo", "$1.20 of $5.00", "The model works now.", "https://krater.example.com/projects/1",
                            "&lt;b&gt;Not HTML&lt;/b&gt;", "Stop these emails")
    expect(html).not_to include("<b>Not HTML</b>", "do not actively monitor")
    expect(mail.text_part.body.to_s).to include("== Glacier Echo ==", "Budget used: $1.20 of $5.00", "> The model works now.", "<b>Not HTML</b>")
  end

  it "never sends the same report twice" do
    perform_enqueued_jobs do
      send_report
      expect(send_report).to eq("queued" => 0, "sent" => 1, "skipped" => nil)
    end
    SendReportEmailJob.perform_now(ReportEmail.sole.id)

    expect(deliveries.size).to eq(1)
  end

  it "starts a report again when its job was lost" do
    send_report
    expect { send_report }.not_to have_enqueued_job(SendReportEmailJob)

    ReportEmail.sole.update_columns(updated_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations
    expect { send_report }.to have_enqueued_job(SendReportEmailJob)
  end

  it "waits and tries again when the mail provider is busy" do
    send_report
    message = instance_double(ActionMailer::MessageDelivery)
    allow(message).to receive(:deliver_now).and_raise(Resend::Error::RateLimitExceededError.new("slow down"))
    allow(MonthlyReportMailer).to receive(:report).and_return(message)

    expect { SendReportEmailJob.perform_now(ReportEmail.sole.id) }.to have_enqueued_job(SendReportEmailJob)
    expect(ReportEmail.sole).to have_attributes(status: "queued", content: be_present)
  end

  it "does not try again after another error" do
    send_report
    allow(MonthlyReportMailer).to receive(:report).and_raise(Resend::Error::InvalidRequestError.new("bad address"))

    expect { SendReportEmailJob.perform_now(ReportEmail.sole.id) }.to raise_error(Resend::Error::InvalidRequestError)
    expect(ReportEmail.sole).to have_attributes(status: "failed", content: nil)
  end

  it "skips a member who stopped the emails, but not an admin" do
    ReportOptOut.set!("member", out: true, user: member)

    expect(send_report).to eq("queued" => 0, "sent" => 0, "skipped" => "opted_out")
    expect(send_report(report.merge(kind: "admin", reference: "a"))["queued"]).to eq(1)
  end

  describe "a guardian's report" do
    let(:guardian_report) { report.merge(kind: "guardian", reference: "2027-01/guardian/1", subject: "Ada's January") }

    it "goes to each guardian who asked for it, and tells the app no address" do
      first = create(:guardian_contact, :wants_reports, user: member)
      second = create(:guardian_contact, :wants_reports, user: member)
      create(:guardian_contact, :confirmed, user: member)
      create(:guardian_contact, user: member, monthly_reports: true) # nobody confirmed this address

      perform_enqueued_jobs { send_report(guardian_report) }

      expect(deliveries.flat_map(&:to)).to contain_exactly(first.email, second.email)
      expect(deliveries.first.html_part.body.to_s).to include("parent or guardian of Ada and asked for it")
      expect(response.body).not_to include("@")
    end

    it "gives the app the same answer whether nobody, one or two guardians get it" do
      same = { "queued" => 0, "sent" => 0, "skipped" => nil }
      expect(send_report(guardian_report)).to eq(same)

      2.times do |n|
        create(:guardian_contact, :wants_reports, user: member)
        expect(send_report(guardian_report.merge(reference: "2027-0#{n + 2}/guardian/1"))).to eq(same)
      end
      expect(ReportEmail.count).to eq(3)
      expect(send_report(guardian_report.merge(sub: "PWLNOBODY"))).to eq(same)
    end

    it "sends nothing without a yes, a standing consent, or a member under 18" do
      contact = create(:guardian_contact, :confirmed, user: member)
      send_report(guardian_report)

      contact.update!(monthly_reports: true)
      member.guardian_consents.sole.record_revoke!
      send_report(guardian_report)

      member.update_columns(birthday_ciphertext: User.generate_birthday_ciphertext(20.years.ago.to_date)) # rubocop:disable Rails/SkipsModelValidations
      send_report(guardian_report)
      expect(response).to have_http_status(:accepted)
      expect(ReportEmail.count).to eq(0)
    end

    it "checks again when the email goes out" do
      contact = create(:guardian_contact, :wants_reports, user: member)
      send_report(guardian_report)
      contact.update!(monthly_reports: false)

      perform_enqueued_jobs

      expect(deliveries).to be_empty
      expect(ReportEmail.sole).to have_attributes(status: "skipped", content: nil)
    end
  end

  describe "a partner's report" do
    let(:partner_report) { report.except(:sub).merge(kind: "partner", reference: "2027-01/partner/1", to: "Lab@Partner.example", pdf:) }

    def pdf = { name: "January 2027.pdf", data: Base64.strict_encode64("%PDF-1.7 test") }

    it "goes to the address with the PDF, and can be stopped" do
      perform_enqueued_jobs { send_report(partner_report) }

      mail = deliveries.sole
      expect(mail.to).to eq(["lab@partner.example"])
      expect(mail.attachments.sole).to have_attributes(filename: "January 2027.pdf")
      expect(ReportEmail.sole.to).to be_nil

      post URI(mail["List-Unsubscribe"].to_s[/<(.+)>/, 1]).path
      expect(send_report(partner_report.merge(reference: "2027-02/partner/1"))["skipped"]).to eq("opted_out")
    end

    it "needs a real address and a real PDF" do
      send_report(partner_report.merge(to: "nope"))
      expect(response).to have_http_status(:unprocessable_content)
      send_report(partner_report.merge(pdf: { name: "x.pdf", data: Base64.strict_encode64("<html>") }))
      expect(response).to have_http_status(:unprocessable_content)
      send_report(report.merge(pdf:))
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "refuses a link to another site and an unknown block" do
    ["https://evil.example/x", "http://krater.example.com/", "javascript:alert(1)", "https://a@krater.example.com/"].each do |url|
      send_report(report.merge(blocks: [{ type: "link", text: "Go", url: }]))
      expect(response).to have_http_status(:unprocessable_content), url
    end
    [[], [{ type: "html", text: "x" }], [{ type: "text", text: "x" * 6001 }], [{ type: "facts", items: ["x"] }], "x", ["x"]].each do |bad|
      send_report(report.merge(blocks: bad))
      expect(response).to have_http_status(:unprocessable_content), bad.inspect.first(80)
    end
    expect(ReportEmail.count).to eq(0)
  end

  it "says the same for an unknown person and one the app may not serve" do
    unknown = send_report(report.merge(sub: "PWLNOBODY"))
    member.guardian_consents.sole.record_revoke!

    expect(send_report).to eq(unknown)
    expect(unknown).to eq("queued" => 0, "sent" => 0, "skipped" => "no_recipients")
  end

  it "needs an app token with the reports scope" do
    [app_token(scopes: "directory"), app_token(resource_owner_id: member.id)].each do |token|
      send_report(token:)
      expect(response).to have_http_status(:forbidden)
    end
    application.update!(scopes: "openid directory")
    send_report
    expect(response).to have_http_status(:forbidden)
    post api_v1_monthly_reports_path, params: report, as: :json
    expect(response).to have_http_status(:unauthorized)
  end

  it "is off until there is an inbox for replies" do
    allow(MonthlyReports).to receive(:reply_to).and_return(nil)

    expect(send_report["error"]).to eq("reports_off")
    expect(response).to have_http_status(:service_unavailable)
  end
end
