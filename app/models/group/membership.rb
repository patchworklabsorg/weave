# frozen_string_literal: true

# One user's place in one group.
#
# A membership with an `expires_at` in the past grants nothing: every access
# check goes through the `active` scope. ExpireGroupMembershipsJob then removes
# the row, and PaperTrail keeps the record of who lost access and when.
#
# `source` says who manages the row. `system` rows belong to the attribute sync
# for system groups and are never touched by hand; `manual` rows are added in
# the admin panel.
#
# Who manages a group is not in here: that is a GroupGrant.
# == Schema Information
#
# Table name: group_memberships
# Database name: primary
#
#  id          :bigint           not null, primary key
#  expires_at  :datetime
#  source      :string           default("manual"), not null
#  created_at  :datetime         not null
#  updated_at  :datetime         not null
#  added_by_id :bigint
#  group_id    :bigint           not null
#  user_id     :bigint           not null
#
# Indexes
#
#  index_group_memberships_on_added_by_id           (added_by_id)
#  index_group_memberships_on_expires_at            (expires_at) WHERE (expires_at IS NOT NULL)
#  index_group_memberships_on_group_id_and_user_id  (group_id,user_id) UNIQUE
#  index_group_memberships_on_user_id               (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (added_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (group_id => groups.id)
#  fk_rails_...  (user_id => users.id)
#
class Group::Membership < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :gmem

  self.table_name = "group_memberships"

  # GroupGrant replaced the manager role. A later migration drops the column.
  self.ignored_columns += ["role"]

  has_paper_trail

  enum :source, { manual: "manual", system: "system" }, default: "manual", validate: true

  belongs_to :group
  belongs_to :user
  belongs_to :added_by, class_name: "User", optional: true

  scope :active, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  # Keeps the effective memberships in line, and revokes the app access that
  # ends with a membership (see GroupGraph).
  around_save GroupGraph::Writes
  around_destroy GroupGraph::Writes

  # Services keep their own access in sync from these (docs/WEBHOOKS.md).
  # They run in the transaction: the user and group rows still exist when an
  # account or a group is deleted.
  after_create :emit_member_added
  after_destroy :emit_member_removed

  validates :user_id, uniqueness: { scope: :group_id, message: "is already in this group" }
  validate :expires_in_the_future, if: -> { expires_at.present? && will_save_change_to_expires_at? }
  validate :privileged_group_added_by_superadmin, if: -> { manual? && joins_group? }

  def expired? = expires_at.present? && expires_at <= Time.current

  def active? = !expired?

  private

  def emit_member_added
    data = WebhookPayloads.group_membership(self, reason: "added", actor: added_by || WebhookPayloads.current_actor)
    WebhookDispatcher.emit("group.member_added", data)
  end

  def emit_member_removed
    data = WebhookPayloads.group_membership(self, reason: removal_reason, actor: WebhookPayloads.current_actor)
    WebhookDispatcher.emit("group.member_removed", data)
  end

  # A membership ends by hand (or by a system sync), by expiry, or with its
  # group or its account.
  def removal_reason
    case destroyed_by_association&.active_record&.name
    when "Group" then "group_deleted"
    when "User" then "account_deleted"
    else expired? ? "expired" : "removed"
    end
  end

  def expires_in_the_future
    errors.add(:expires_at, "must be in the future") if expires_at <= Time.current
  end

  # A new row, or an expired row that starts again.
  def joins_group?
    return true if new_record?

    will_save_change_to_expires_at? && expires_at_in_database.present? && expires_at_in_database <= Time.current
  end

  # Every path that adds a member (a group manager, an approved access
  # request, the admin panel, a rake task) passes here.
  def privileged_group_added_by_superadmin
    return if group.nil? || added_by&.superadmin?

    held = if group.holds_patch_roles? then "patch roles"
           elsif group.passes_on_grants? then "permissions on other groups"
           end
    errors.add(:base, "Only a superadmin can add a member to #{group.name}, because the group holds #{held}") if held
  end

end
