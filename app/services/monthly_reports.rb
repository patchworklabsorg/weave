# frozen_string_literal: true

# Monthly reports that an app (Krater) writes and Weave sends. The app never
# learns a guardian's address, or that there is one: it names the member, and
# Weave finds who may get the report.
#
# Kinds of report:
# - member: the member it is about
# - guardian: each parent or guardian of the member who asked for it (see
#   GuardianContact#receives_reports?). Only for a member under 18 with a
#   standing consent
# - reviewer, admin: a person on the app's team
# - partner: an address that the app sends, for someone with no account
#
# The app gives each report a `reference`. Asking again with the same one sends
# nothing twice (see ReportEmail). Who may get a report is checked when the app
# asks and again when the email goes out.
#
# Sending is off until `REPORTS_REPLY_TO` names the inbox for replies.
module MonthlyReports
  KINDS = ReportEmail::KINDS
  # A row that waits longer than this lost its job, so asking again starts it.
  STALE = 10.minutes

  Result = Data.define(:queued, :sent, :skipped, :errors) do
    def initialize(queued: 0, sent: 0, skipped: nil, errors: []) = super

    def success? = errors.empty?
  end

  class << self
    def reply_to(env = ENV) = env["REPORTS_REPLY_TO"].to_s.strip.presence

    def on? = reply_to.present?

    # user: the member or the person on the team. to: the partner's address.
    # content: a ReportContent.
    def request(application:, kind:, reference:, content:, user: nil, to: nil)
      stored = content.to_h
      return Result.new(errors: content.errors) if stored.nil?

      recipients, reason = recipients(application, kind, user, to)
      return Result.new(skipped: reason) if recipients.empty?

      emails = recipients.map { |recipient| record(application, kind, reference, stored, recipient) }
      emails.each { |email| SendReportEmailJob.perform_later(email.id) if email.previously_new_record? || lost?(email) }
      Result.new(queued: emails.count { |email| %w[queued sending].include?(email.status) },
                 sent: emails.count { |email| email.status == "sent" })
    end

    # The address, or nil when the person may not get this report now.
    def address_for(email)
      case email.kind
      when "guardian"
        contact = email.guardian_contact
        contact.email if contact&.receives_reports? && AppAccess.permitted?(contact.user, email.application)
      when "partner"
        email.to unless ReportOptOut.out?("partner", email_digest: ReportOptOut.digest(email.to))
      else
        email.user.email if user_problem(email.application, email.kind, email.user).nil?
      end
    end

    private

    # [the recipients, why there are none]
    def recipients(application, kind, user, to)
      case kind
      when "partner"
        digest = ReportOptOut.digest(to)
        return [[], "opted_out"] if ReportOptOut.out?("partner", email_digest: digest)

        [[{ recipient_key: "partner:#{digest}", to: }], nil]
      when "guardian"
        return [[], "no_recipients"] unless user && AppAccess.permitted?(user, application)

        # A merge of two accounts can leave one parent on file twice.
        contacts = user.guardian_contacts.order(:id).select(&:receives_reports?).uniq(&:email)
        [contacts.map { |contact| { recipient_key: "guardian:#{contact.id}", user:, guardian_contact: contact } }, "no_recipients"]
      else
        problem = user_problem(application, kind, user)
        problem ? [[], problem] : [[{ recipient_key: "user", user: }], nil]
      end
    end

    def user_problem(application, kind, user)
      return "no_recipients" unless user&.can_authenticate? && user.email_verified? && AppAccess.permitted?(user, application)

      "opted_out" if kind != "admin" && ReportOptOut.out?(kind, user:)
    end

    def record(application, kind, reference, content, recipient)
      ReportEmail.create_with(kind:, content:, **recipient.except(:recipient_key))
                 .create_or_find_by!(application:, reference:, recipient_key: recipient[:recipient_key])
    end

    def lost?(email) = email.status == "queued" && email.updated_at.before?(STALE.ago)

  end
end
