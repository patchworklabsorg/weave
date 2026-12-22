# frozen_string_literal: true

# The semantic log of what admins do to user accounts: who, why, and the names
# of the changed fields. PaperTrail keeps the field-level diff.
#
# Each event is a PublicActivity::Activity: the trackable is the user, the
# owner is the admin, and the parameters hold "reason" and "changed_fields"
# (names only, never values). Write it in the same transaction as the change,
# so a change can't exist without its reason.
#
# Admins read the events on /admin/audit_log. The user sees that it happened
# on /activity (see MemberActivity), without the admin or the reason. An event
# stays after the user or the admin is deleted, without the link to them. A new
# event needs an entry in EVENTS, and a member title only if the user may see
# it.
module AdminActivity
  Event = Data.define(:label, :member_title)

  EVENTS = {
    "user.admin_update"                           => Event.new("Edited the account", "An admin changed your account"),
    "user.admin_regenerate_weave_id"              => Event.new("Regenerated the Weave ID", "An admin gave you a new Weave ID"),
    "user.admin_grant_code_of_conduct_exemption"  => Event.new("Exempted from the Code of Conduct", "An admin exempted you from the Code of Conduct"),
    "user.admin_remove_code_of_conduct_exemption" => Event.new("Removed the Code of Conduct exemption", "An admin removed your Code of Conduct exemption")
  }.freeze

  MEMBER_VISIBLE_KEYS = EVENTS.select { |_key, event| event.member_title }.keys.freeze

  REASON_MAX_LENGTH = 500
  REASON_REQUIRED = "Give a reason for this change."

  # Columns that change with every save and say nothing.
  IGNORED_FIELDS = %w[created_at updated_at].freeze
  # The stored form of an encrypted field. The field itself is in the list too.
  ENCRYPTED_COLUMN = /_(ciphertext|bidx)\z/
  FIELD_LABELS = {
    "p_id"            => "Weave ID",
    "password_digest" => "password",
    "role"            => "access level",
    "manager_id"      => "manager",
    "slack_title"     => "job title"
  }.freeze

  class << self
    # action is the part of the key after "user.".
    def record!(user, action, by:, reason:, changed_fields: [])
      key = "user.#{action}"
      raise KeyError, "Unknown admin activity #{key}" unless EVENTS.key?(key)
      raise ArgumentError, REASON_REQUIRED if reason.blank?

      user.create_activity!(key:, owner: by, parameters: { "reason" => reason, "changed_fields" => loggable_fields(changed_fields) })
    end

    def loggable_fields(names) = names.grep_v(ENCRYPTED_COLUMN) - IGNORED_FIELDS

    # Newest first. Only events about users the viewer may see. Weave no
    # longer knows the access level of a deleted user, so only an owner, who
    # may see everyone, sees those.
    def visible_to(viewer)
      activities = PublicActivity::Activity.where(key: EVENTS.keys).order(id: :desc)
      viewer.owner? ? activities : activities.where(trackable_type: "User", trackable_id: Admin::UserPolicy::Scope.new(viewer, User).resolve.select(:id))
    end

    # Events whose user, admin or reason matches the term.
    def search(activities, term)
      pattern = "%#{User.sanitize_sql_like(term.to_s.strip)}%"
      people = User.search(term).select(:id)
      activities.where(trackable_type: "User", trackable_id: people)
                .or(activities.where(owner_type: "User", owner_id: people))
                .or(activities.where("activities.parameters ->> 'reason' ILIKE ?", pattern))
    end

    def label(activity) = EVENTS.fetch(activity.key).label

    def field_labels(activity)
      activity.parameters.fetch("changed_fields", []).map { |field| FIELD_LABELS.fetch(field) { field.delete_prefix("slack_").humanize(capitalize: false) } }
    end

  end
end
