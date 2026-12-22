# frozen_string_literal: true

# Emails everyone who must be on a booked identity call, the day before and
# again 15 minutes before: the member, the verifier who booked it, and the
# parent or guardian who consented for a member under 18.
#
# The call_reminder_sent event marks a reminder as sent for one call time, so
# running it again sends nothing new, and a moved call gets new reminders.
class RemindVerificationCallsJob < ApplicationJob
  queue_as :default

  # How long before the call each reminder goes out, the closest one first.
  LEAD_TIMES = { "soon" => 15.minutes, "day_before" => 24.hours }.freeze

  def perform
    Verification.call_scheduled.where(call_scheduled_for: Time.current..LEAD_TIMES.values.max.from_now)
                .find_each { |verification| remind(verification) }
  end

  private

  def remind(verification)
    verification.with_lock do
      # Another run, a moved call or an outcome can come before the lock.
      next unless verification.call_scheduled? && verification.user && verification.call_scheduled_for.future?

      reminder = due_reminder(verification)
      next if reminder.nil?

      parties = parties_for(verification)
      VerificationEvent.record!(verification, :call_reminder_sent, reminder:, at: verification.call_scheduled_for.iso8601,
                                                                   parties: parties.keys)
      parties.each_value { |recipient| VerificationMailer.call_reminder(verification, recipient, reminder).deliver_later }
    end
  end

  # Only the closest reminder counts: after an outage, a call in 10 minutes
  # gets one email and not two. A call booked inside the lead time gets no
  # reminder for it, because the booking was just now.
  def due_reminder(verification)
    call_at = verification.call_scheduled_for
    reminder, lead_time = LEAD_TIMES.find { |_, time| call_at <= time.from_now }
    return if reminder.nil?

    booked_at = verification.events.where(kind: "call_scheduled").maximum(:created_at)
    return if booked_at&.after?(call_at - lead_time)

    sent = verification.events.where(kind: "call_reminder_sent")
    reminder unless sent.exists?(["data @> ?", { reminder:, at: call_at.iso8601 }.to_json])
  end

  def parties_for(verification)
    member = verification.user
    verifier = verification.call_scheduled_by
    {
      member:,
      verifier: (verifier if verifier&.identity_team),
      guardian: (member.guardian_consents.granted.order(:granted_at).last if member.minor?)
    }.compact
  end

end
