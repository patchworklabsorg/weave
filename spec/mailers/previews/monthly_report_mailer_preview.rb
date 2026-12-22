# frozen_string_literal: true

# Preview at http://localhost:3000/rails/mailers/monthly_report_mailer
# Nothing is written.
class MonthlyReportMailerPreview < ActionMailer::Preview
  def member = MonthlyReportMailer.report(email("member"), "ada@example.org")

  def admin = MonthlyReportMailer.report(email("admin"), "admin@example.org")

  private

  def blocks
    [
      { "type" => "heading", "text" => "Glacier Echo" },
      { "type" => "text", "text" => "A model that finds cracks in glaciers from their sound." },
      { "type" => "facts", "items" => [{ "label" => "Budget used", "value" => "$1.20 of $5.00" }, { "label" => "Jobs", "value" => "3" }] },
      { "type" => "quote", "text" => "The first model trains to the end now.", "by" => "The team, January 12" }
    ]
  end

  def email(kind)
    content = { "subject" => "Your January on Krater", "blocks" => blocks }
    ReportEmail.new(id: 0, kind:, reference: "preview", user: User.first, application: Doorkeeper::Application.first, content:)
  end

end
