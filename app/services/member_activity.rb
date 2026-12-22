# frozen_string_literal: true

# The history of one account, for its owner (/activity and the takeout file).
# A short, chosen list, so it stays readable:
#
# - Sign-ins, and sessions that were signed out or revoked. A session that ran
#   out of time is not an event.
# - What admins changed (AdminActivity): the fields, not the admin or the
#   reason, which are for the admins.
# - Break-glass opens of the member's ID image, once the member notice is
#   sent. A notice that waits, or that a fraud investigation holds back (see
#   BreakGlass), must not show here first.
#
# Impersonation is not listed: only admins see it (see Impersonation).
module MemberActivity
  LIMIT = 100

  Entry = Data.define(:kind, :title, :detail, :at)

  class << self
    # The newest entries first, at most limit (nil for all).
    def for(user, limit: LIMIT)
      entries = [sign_ins(user, limit), ended_sessions(user, limit), admin_changes(user, limit), break_glass_opens(user, limit)]
                .flatten.sort_by(&:at).reverse
      limit ? entries.first(limit) : entries
    end

    private

    def sign_ins(user, limit)
      user.user_sessions.not_impersonated.order(created_at: :desc).limit(limit).map do |session|
        Entry.new(kind: "sign_in", title: "Signed in", detail: device(session), at: session.created_at)
      end
    end

    def ended_sessions(user, limit)
      user.user_sessions.not_impersonated.where.not(signed_out_at: nil).order(signed_out_at: :desc).limit(limit).map do |session|
        Entry.new(kind: "session_ended", title: "Session signed out or revoked", detail: device(session), at: session.signed_out_at)
      end
    end

    def admin_changes(user, limit)
      user.activities.where(key: AdminActivity::MEMBER_VISIBLE_KEYS).order(id: :desc).limit(limit).map do |activity|
        fields = AdminActivity.field_labels(activity)
        Entry.new(kind: "admin_change", title: AdminActivity::EVENTS.fetch(activity.key).member_title,
                  detail: ("Changed: #{fields.to_sentence}" if fields.any?), at: activity.created_at)
      end
    end

    # The notice email gives the date and the reason, so this does too.
    def break_glass_opens(user, limit)
      BreakGlassNotice.where(recipient: user, recipient_kind: "member").where.not(sent_at: nil)
                      .includes(break_glass_decryption: :break_glass_record).order(sent_at: :desc).limit(limit).map do |notice|
        Entry.new(kind: "break_glass", title: "Your stored ID image was opened",
                  detail: "Reason: #{notice.break_glass_record.reason}", at: notice.break_glass_decryption.created_at)
      end
    end

    def device(session) = [session.device_info, session.os_info, session.ip].compact_blank.join(", ").presence

  end
end
