# frozen_string_literal: true

# Lets a user, or every member of a group, do something with one group. Only a
# superadmin gives a grant. GroupPermissions answers who may do what.
#
# - `view`: see the members of the group.
# - `manage_members`: add and remove members, decide access requests, and nest
#   teams. It includes `view`.
# - `link_apps`: link the group to an app.
#
# A `recursive` grant also covers every group inside the group. A grant is not
# a membership: its holder does not have to be in the group.
# == Schema Information
#
# Table name: group_grants
# Database name: primary
#
#  id            :bigint           not null, primary key
#  expires_at    :datetime
#  grantee_type  :string           not null
#  permission    :string           not null
#  recursive     :boolean          default(FALSE), not null
#  created_at    :datetime         not null
#  updated_at    :datetime         not null
#  created_by_id :bigint
#  grantee_id    :bigint           not null
#  group_id      :bigint           not null
#
# Indexes
#
#  index_group_grants_on_created_by_id  (created_by_id)
#  index_group_grants_on_grantee        (grantee_type,grantee_id)
#  index_group_grants_uniqueness        (group_id,grantee_type,grantee_id,permission) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (group_id => groups.id) ON DELETE => cascade
#
class GroupGrant < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :ggr

  has_paper_trail

  GRANTEE_TYPES = %w[User Group].freeze

  enum :permission, { view: "view", manage_members: "manage_members", link_apps: "link_apps" }, validate: true, prefix: :permits

  belongs_to :group
  belongs_to :grantee, polymorphic: true
  belongs_to :created_by, class_name: "User", optional: true

  scope :active, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }
  scope :expired, -> { where(expires_at: ...Time.current) }

  # The grants a user holds: their own, and those of the groups they are in.
  scope :held_by, lambda { |user|
    where(grantee_type: "User", grantee_id: user.id)
      .or(where(grantee_type: "Group", grantee_id: user.effective_group_memberships.select(:group_id)))
  }

  # The grants that cover a group: its own, and the recursive ones on the
  # groups above it.
  scope :covering, lambda { |group|
    above = GroupClosure.where(descendant_id: group.id, depth: 1..).select(:ancestor_id)
    where(group_id: group.id).or(where(recursive: true, group_id: above))
  }

  validates :grantee_type, inclusion: { in: GRANTEE_TYPES }
  validates :permission, uniqueness: { scope: [:group_id, :grantee_type, :grantee_id], message: "was already given to them" }
  validate :members_managed_by_hand, if: -> { permits_manage_members? && group }
  validate :expires_in_the_future, if: -> { expires_at.present? && will_save_change_to_expires_at? }

  def expired? = expires_at.present? && expires_at <= Time.current

  private

  def members_managed_by_hand
    return if group.manual?

    errors.add(:base, "Nobody manages the members of #{group.name} by hand: it is a system group")
  end

  def expires_in_the_future
    errors.add(:expires_at, "must be in the future") if expired?
  end

end
