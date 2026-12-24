# frozen_string_literal: true

# A monthly report that an app wrote (see MonthlyReports and ReportContent).
class MonthlyReportMailer < ApplicationMailer
  def report(email, recipient)
    content = email.content
    @blocks = content.fetch("blocks")
    @program = email.application.patch&.name || email.application.name
    # The email history of a guardian belongs to the member, so the deletion
    # pipeline deletes it with the account.
    @user = email.user
    @member = email.guardian_contact&.user
    unsubscribe_headers(ReportPreference.for_email(email))
    attach(content["pdf"])

    mail(to: recipient, from: email_address_with_name(Weave.mail_address, @program), reply_to: MonthlyReports.reply_to,
         subject: env_subject(content.fetch("subject")),
         # Resend sends one email for one key, also when its answer was lost.
         options: { idempotency_key: "report-email-#{email.id}" })
  end

  private

  # The mail program's own "unsubscribe" button (RFC 8058).
  def unsubscribe_headers(preference)
    return if preference.nil?

    token = preference.token
    @preference_url = report_preference_url(token:)
    headers["List-Unsubscribe"] = "<#{unsubscribe_report_preference_url(token:)}>"
    headers["List-Unsubscribe-Post"] = "List-Unsubscribe=One-Click"
  end

  def attach(pdf)
    return if pdf.nil?

    attachments[pdf.fetch("name")] = { mime_type: "application/pdf", content: Base64.strict_decode64(pdf.fetch("data")) }
  end

end
