# frozen_string_literal: true

# Every group that is inside another at any depth, and each group inside
# itself at depth 0. Derived: only GroupGraph writes it.
# == Schema Information
#
# Table name: group_closures
# Database name: primary
#
#  id            :bigint           not null, primary key
#  depth         :integer          not null
#  ancestor_id   :bigint           not null
#  descendant_id :bigint           not null
#
# Indexes
#
#  index_group_closures_on_ancestor_id_and_descendant_id  (ancestor_id,descendant_id) UNIQUE
#  index_group_closures_on_descendant_id                  (descendant_id)
#
# Foreign Keys
#
#  fk_rails_...  (ancestor_id => groups.id) ON DELETE => cascade
#  fk_rails_...  (descendant_id => groups.id) ON DELETE => cascade
#
class GroupClosure < ApplicationRecord
  belongs_to :ancestor, class_name: "Group"
  belongs_to :descendant, class_name: "Group"

  def readonly? = true

end
