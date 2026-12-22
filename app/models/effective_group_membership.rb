# frozen_string_literal: true

# Who counts as a member of a group: its own members and the members of every
# group inside it. Derived: only GroupGraph writes it.
#
# `expires_at` is the latest expiry of the memberships that reach the group
# (null when one never expires). `direct` says that the user has a membership
# of the group itself.
#
# App access, the `groups` and `roles` claims and the directory read this.
# Patch roles and the onboarding waivers read direct memberships only
# (Group::Membership), so nesting never passes them on.
# == Schema Information
#
# Table name: effective_group_memberships
# Database name: primary
#
#  id         :bigint           not null, primary key
#  direct     :boolean          not null
#  expires_at :datetime
#  group_id   :bigint           not null
#  user_id    :bigint           not null
#
# Indexes
#
#  index_effective_group_memberships_on_expires_at            (expires_at)
#  index_effective_group_memberships_on_group_id_and_user_id  (group_id,user_id)
#  index_effective_group_memberships_on_user_id_and_group_id  (user_id,group_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (group_id => groups.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => cascade
#
class EffectiveGroupMembership < ApplicationRecord
  belongs_to :user
  belongs_to :group

  scope :active, -> { where(expires_at: nil).or(where(expires_at: Time.current..)) }

  # The scope that every reader uses, so one line here puts them all back on
  # direct memberships: `active.where(direct: true)`.
  scope :for_readers, -> { active }

  def readonly? = true

end
