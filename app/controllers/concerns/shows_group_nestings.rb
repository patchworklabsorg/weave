# frozen_string_literal: true

# What groups/_nestings and groups/_through_members show about @group.
module ShowsGroupNestings
  private

  # may_change: false hides every control, whatever the policy says.
  def load_nestings(may_change: true)
    @may_change_nestings = may_change
    @child_nestings = @group.child_nestings.includes(:child_group).sort_by { |nesting| nesting.child_group.name }
    @parent_nestings = @group.parent_nestings.includes(:parent_group).sort_by { |nesting| nesting.parent_group.name }
    @child_candidates = GroupNesting.child_candidates(@group).order(:name).select { |child| may_nest?(child, @group) }
    @move_targets = @child_nestings.to_h do |nesting|
      parents = GroupNesting.parent_candidates(nesting.child_group).order(:name)
      [nesting, parents.select { |parent| may_nest?(nesting.child_group, parent) }]
    end
    @through_members = GroupThroughMembers.new(@group)
  end

  def may_nest?(child_group, parent_group) = @may_change_nestings && policy(GroupNesting.new(child_group:, parent_group:)).create?

end
