# frozen_string_literal: true

# One group inside another: a member of the child counts as a member of the
# parent, and of every group above it, for app access (see GroupGraph).
#
# A team goes inside a team or an access group, and an access group goes
# inside an access group. An access group never goes inside a team, because
# then the members of a team would depend on who may use an app. A system
# group follows user attributes, so it can be a child but never a parent.
# == Schema Information
#
# Table name: group_nestings
# Database name: primary
#
#  id              :bigint           not null, primary key
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  child_group_id  :bigint           not null
#  created_by_id   :bigint
#  parent_group_id :bigint           not null
#
# Indexes
#
#  index_group_nestings_on_child_group_id_and_parent_group_id  (child_group_id,parent_group_id) UNIQUE
#  index_group_nestings_on_created_by_id                       (created_by_id)
#  index_group_nestings_on_parent_group_id                     (parent_group_id)
#
# Foreign Keys
#
#  fk_rails_...  (child_group_id => groups.id) ON DELETE => cascade
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (parent_group_id => groups.id) ON DELETE => cascade
#
class GroupNesting < ApplicationRecord
  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :gnest

  has_paper_trail

  belongs_to :child_group, class_name: "Group", inverse_of: :parent_nestings
  belongs_to :parent_group, class_name: "Group", inverse_of: :child_nestings
  belongs_to :created_by, class_name: "User", optional: true

  around_save GroupGraph::Writes
  around_destroy GroupGraph::Writes

  validates :child_group_id, uniqueness: { scope: :parent_group_id, message: "is already in this group" }
  validate :pair_allowed, if: -> { child_group && parent_group }

  # The groups that the rules allow inside `parent`, and the groups that
  # `child` may go inside. GroupGraph still checks the depth when one is saved.
  def self.child_candidates(parent)
    return Group.none if parent.system?

    groups = Group.where.not(id: GroupClosure.where(descendant_id: parent.id).select(:ancestor_id))
                  .where.not(id: parent.child_nestings.select(:child_group_id))
    parent.purpose_team? ? groups.purpose_team : groups
  end

  def self.parent_candidates(child)
    groups = Group.manual.where.not(id: GroupClosure.where(ancestor_id: child.id).select(:descendant_id))
                  .where.not(id: child.parent_nestings.select(:parent_group_id))
    child.purpose_access? ? groups.purpose_access : groups
  end

  private

  def pair_allowed
    errors.add(:base, "#{parent_group.name} is a system group, so it can't hold other groups") if parent_group.system?
    return unless child_group.purpose_access? && parent_group.purpose_team?

    errors.add(:base, "An access group can't go inside a team")
  end

end
