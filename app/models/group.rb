# frozen_string_literal: true

# A named set of users. Groups are the unit of access: later, an OAuth app is
# opened to groups instead of to people one by one.
#
# A `manual` group is managed by hand in the admin panel. A `system` group is
# kept in sync from user attributes (staff, board, ...), so nobody may rename
# it, delete it, or change its members by hand.
#
# The slug is the stable name that relying parties see, so it never changes
# after the group is created. Renaming a group changes only its display name.
#
# `purpose` says what the group is for. A `team` is part of the org chart. An
# `access` group decides who may use an app. Apps link only to access groups
# (ApplicationAccessGrant, ApplicationRoleAssignment), so a change to a team
# can't change what an app sees. System groups are access groups.
#
# A group can also stand for a sponsored project (for example HackBoston).
# Such a project sets its own onboarding requirements: `waives_code_of_conduct`
# and `waives_slack` turn off the Patchwork code of conduct gate and the
# Patchwork Slack steps for every member of the group (see
# User#code_of_conduct_required?). Only put the project's own people in such a
# group. Members accept the code of conduct in Slack, so a group that waives
# Slack must also waive the code of conduct.
# == Schema Information
#
# Table name: groups
# Database name: primary
#
#  id                     :bigint           not null, primary key
#  deleted_at             :datetime
#  description            :text
#  kind                   :string           default("manual"), not null
#  name                   :string           not null
#  purpose                :string           default("team"), not null
#  slug                   :string           not null
#  waives_code_of_conduct :boolean          default(FALSE), not null
#  waives_slack           :boolean          default(FALSE), not null
#  created_at             :datetime         not null
#  updated_at             :datetime         not null
#  created_by_id          :bigint
#
# Indexes
#
#  index_groups_on_created_by_id  (created_by_id)
#  index_groups_on_deleted_at     (deleted_at)
#  index_groups_on_name           (name) UNIQUE WHERE (deleted_at IS NULL)
#  index_groups_on_slug           (slug) UNIQUE WHERE (deleted_at IS NULL)
#
# Foreign Keys
#
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#
class Group < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :grp

  acts_as_paranoid
  has_paper_trail

  SLUG_FORMAT = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/

  enum :kind, { manual: "manual", system: "system" }, default: "manual", validate: true
  enum :purpose, { team: "team", access: "access" }, default: "team", validate: true, prefix: :purpose

  # A new, deleted or recovered group changes the graph. Prepended, so one
  # GroupGraph.mutate! holds the removal of every membership and nesting too.
  around_create GroupGraph::Writes
  around_update GroupGraph::Writes, if: :purpose_changed?
  around_destroy GroupGraph::Writes, prepend: true
  set_callback :recover, :around, GroupGraph::Writes

  belongs_to :created_by, class_name: "User", optional: true
  # Groups inside this one, and groups this one is inside (see GroupNesting).
  # A deleted group leaves the graph for good: recover brings back no nesting.
  has_many :child_nestings, class_name: "GroupNesting", foreign_key: :parent_group_id, inverse_of: :parent_group, dependent: :destroy
  has_many :parent_nestings, class_name: "GroupNesting", foreign_key: :child_group_id, inverse_of: :child_group, dependent: :destroy
  has_many :child_groups, through: :child_nestings, dependent: :destroy
  has_many :parent_groups, through: :parent_nestings, dependent: :destroy
  has_many :memberships, class_name: "Group::Membership", dependent: :destroy
  has_many :active_memberships, -> { active }, class_name: "Group::Membership", inverse_of: :group, dependent: nil
  # dependent: :destroy removes the join row with its callbacks, never the user.
  has_many :users, through: :active_memberships, dependent: :destroy
  # Everyone who counts as a member, through nested groups too.
  has_many :effective_memberships, -> { for_readers }, class_name: "EffectiveGroupMembership", inverse_of: :group, dependent: nil
  has_many :effective_users, through: :effective_memberships, source: :user
  # Permissions on this group, and permissions its members hold on others.
  has_many :grants, class_name: "GroupGrant", dependent: :destroy, inverse_of: :group
  has_many :held_grants, class_name: "GroupGrant", as: :grantee, dependent: :destroy
  has_many :access_requests, dependent: nil
  has_many :application_access_grants, as: :grantee, dependent: :destroy
  has_many :application_role_assignments, as: :assignee, dependent: :destroy
  has_many :patch_role_assignments, as: :assignee, dependent: :destroy
  has_many :app_group_names, dependent: :destroy

  before_validation :generate_slug, on: :create
  before_validation -> { self.purpose = "access" }, if: :system?

  validates :name, presence: true, length: { maximum: 100 }
  validates :slug, presence: true, length: { maximum: 64 }, format: { with: SLUG_FORMAT }
  validate :name_unique_among_live_groups
  validate :slug_unique_among_live_groups
  validate :slug_unchanged, on: :update
  validate :slug_not_reserved, if: :manual?
  validate :slack_waiver_includes_code_of_conduct
  validate :team_has_no_app_links, on: :update, if: -> { purpose_team? && purpose_changed? }
  validate :purpose_fits_nestings, on: :update, if: :purpose_changed?

  # Turning a waiver off can end app access for the members.
  after_update_commit :revoke_lost_app_access, if: :waiver_removed?
  # A deleted group decides no more access requests.
  after_destroy_commit :cancel_access_requests

  # Whether an app may link to the group. The row lock makes a link and a
  # change of the purpose wait for each other (see #team_has_no_app_links).
  def self.access_for_link?(id) = lock("FOR SHARE").where(id:).pick(:purpose) == "access"

  def to_param = slug

  # Hand edits (rename, delete, member changes) are allowed on manual groups
  # only. System groups follow user attributes.
  def editable? = manual?

  # A group that holds a patch role gives that role to every member, and a
  # patch role can open finance data in Quilt. So only a superadmin adds a
  # member to it (see Group::Membership and GroupPolicy#add_member?).
  def holds_patch_roles? = patch_role_assignments.exists?

  # Whether a new member gets permissions on other groups, from a GroupGrant to
  # this group or to a group it is inside. Only a superadmin gives those, so
  # only a superadmin adds a member or a group to this one.
  def passes_on_grants?
    reached = GroupClosure.where(descendant_id: id).select(:ancestor_id)
    GroupGrant.active.exists?(grantee_type: "Group", grantee_id: reached)
  end

  # What makes this group one that only a superadmin adds people to, in words,
  # or nil.
  def held_privilege
    if holds_patch_roles? then "patch roles"
    elsif passes_on_grants? then "permissions on other groups"
    end
  end

  # Every group this one is inside, at any depth.
  def ancestors = Group.where(id: GroupClosure.where(descendant_id: id, depth: 1..).select(:ancestor_id)).order(:name)

  # The group gives its direct members something that nesting never passes on.
  def direct_members_only_note? = waives_code_of_conduct || waives_slack || holds_patch_roles?

  # Whether an app reads this group: an access grant or an app role names it.
  def linked_to_apps? = application_access_grants.exists? || application_role_assignments.exists?

  private

  def generate_slug
    self.slug = name.to_s.parameterize if slug.blank?
  end

  # The unique indexes cover live rows only, so a deleted group frees its name
  # and slug. Check the same thing here to give a form error, not an exception.
  def name_unique_among_live_groups
    return if name.blank?
    return unless Group.where.not(id: id).exists?(["lower(name) = ?", name.downcase])

    errors.add(:name, :taken)
  end

  def slug_unique_among_live_groups
    return if slug.blank?
    return unless Group.where.not(id: id).exists?(slug: slug)

    errors.add(:slug, :taken)
  end

  # System group slugs belong to SystemGroups, even before the system group
  # exists, so a hand-made group can't take one and pick up synced members.
  def slug_not_reserved
    errors.add(:slug, "is reserved for a system group") if SystemGroups::SLUGS.include?(slug)
  end

  def slack_waiver_includes_code_of_conduct
    return unless waives_slack && !waives_code_of_conduct

    errors.add(:waives_slack, "needs the code of conduct waiver too: members accept the code of conduct in Slack")
  end

  def team_has_no_app_links
    GroupGraph.lock!
    Group.lock.where(id:).pick(:id)
    return unless linked_to_apps?

    errors.add(:purpose, "can't be a team while an app uses the group: remove it from the app first")
  end

  # The same rule as GroupNesting: an access group never sits inside a team.
  def purpose_fits_nestings
    if purpose_team? && child_groups.purpose_access.exists?
      errors.add(:purpose, "can't be a team while an access group is inside this group")
    elsif purpose_access? && parent_groups.purpose_team.exists?
      errors.add(:purpose, "can't be an access group while this group is inside a team")
    end
  end

  def waiver_removed?
    %w[waives_code_of_conduct waives_slack].any? do |attribute|
      before, after = saved_changes[attribute]
      before == true && after == false
    end
  end

  def cancel_access_requests
    access_requests.pending.find_each { |request| request.update!(status: "cancelled", decided_at: Time.current) }
  end

  def revoke_lost_app_access
    memberships.pluck(:user_id).each { |user_id| RevokeLostAppAccessJob.perform_later(user_id: user_id) }
  end

  def slug_unchanged
    errors.add(:slug, "can't be changed after the group is created") if slug_changed?
  end

end
