# frozen_string_literal: true

# Sends one monthly report (see MonthlyReports and ReportEmail). Safe to run
# twice: only the run that claims the row sends it.
#
# The mail provider takes a few emails each second, and a month's reports come
# at once, so a refusal for speed is normal and is tried again later. Any other
# error leaves the row as failed and shows in the jobs dashboard.
class SendReportEmailJob < ApplicationJob
  queue_as :low

  retry_on Resend::Error::RateLimitExceededError, wait: ->(executions) { (executions * 20) + rand(20) }, attempts: 15

  def perform(id)
    email = ReportEmail.find_by(id:)
    return unless email&.claim!

    to = MonthlyReports.address_for(email)
    return email.finish!("skipped") if to.nil? || !MonthlyReports.on?

    deliver(email, to)
  end

  private

  def deliver(email, to)
    message = MonthlyReportMailer.report(email, to)
    message.deliver_now
    # An interceptor can stop the email (the staging allowlist, the daily limit).
    email.finish!(message.perform_deliveries ? "sent" : "skipped")
  rescue Resend::Error::RateLimitExceededError
    email.release!
    raise
  rescue
    email.finish!("failed")
    raise
  end

end
