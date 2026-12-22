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

  # The emails go out after the event is committed: jobs go to a separate
  # queue database, so a rollback would not take them back.
  def remind(verification)
    reminder, parties = verification.with_lock { record_reminder(verification) }
    parties&.each_value { |recipient| VerificationMailer.call_reminder(verification, recipient, reminder).deliver_later }
  end

  # Records the reminder that is due. Returns it with its parties, or nil.
  def record_reminder(verification)
    # Another run, a moved call or an outcome can come before the lock.
    return unless verification.call_scheduled? && verification.user && verification.call_scheduled_for.future?

    call_at = verification.call_scheduled_for
    # Only the closest reminder counts: after an outage, a call in 10 minutes
    # gets one email and not two.
    reminder, lead_time = LEAD_TIMES.find { |_, time| call_at <= time.from_now }
    return if reminder.nil? || sent?(verification, reminder, call_at)

    parties = parties_for(verification, booked_late: booked_after?(verification, call_at - lead_time))
    return if parties.empty?

    VerificationEvent.record!(verification, :call_reminder_sent, reminder:, at: call_at.iso8601, parties: parties.keys)
    [reminder, parties]
  end

  def sent?(verification, reminder, call_at)
    verification.events.where(kind: "call_reminder_sent").exists?(["data @> ?", { reminder:, at: call_at.iso8601 }.to_json])
  end

  def booked_after?(verification, time)
    verification.events.where(kind: "call_scheduled").maximum(:created_at)&.after?(time)
  end

  # booked_late: the call was booked or moved after this reminder was due. The
  # member just got the booking email and the verifier just booked it, but
  # nobody told the guardian the time.
  def parties_for(verification, booked_late:)
    member = verification.user
    verifier = verification.call_scheduled_by
    guardian = member.guardian_consents.granted.order(:granted_at).last if member.minor?
    return { guardian: }.compact if booked_late

    { member:, verifier: (verifier if verifier&.identity_team), guardian: }.compact
  end

end
