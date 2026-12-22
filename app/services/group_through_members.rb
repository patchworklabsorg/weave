# frozen_string_literal: true

# The people who count as members of a group only because they are in a group
# inside it, each with the way they get there, for the group pages.
class GroupThroughMembers
  # `ways` lists the groups between the person and the group, lowest first:
  # [["Design", "Product"]] is a member of Design, which is inside Product.
  Row = Data.define(:user, :ways, :expires_at)

  # `everyone` can be inside a group, so the page shows only the first ones.
  LIMIT = 100

  def initialize(group)
    @group = group
  end

  def count = @count ||= memberships.count

  def rows
    @rows ||= begin
      shown = memberships.joins(:user).includes(:user).order("users.first_name", "users.last_name", :id).limit(LIMIT).to_a
      sources = Group::Membership.active.where(user_id: shown.map(&:user_id), group_id: ways.keys)
                                 .pluck(:user_id, :group_id).group_by(&:first)
      shown.map do |membership|
        group_ids = sources.fetch(membership.user_id, []).map(&:last)
        Row.new(user: membership.user, ways: ways.values_at(*group_ids).sort, expires_at: membership.expires_at)
      end
    end
  end

  private

  # The `direct` column stays true until an expired membership is removed, so
  # this asks the memberships.
  def memberships = @group.effective_memberships.active.where.not(user_id: @group.memberships.active.select(:user_id))

  # The shortest way up from each group inside this one, by group id.
  def ways
    @ways ||= begin
      children = GroupNesting.includes(:child_group).group_by(&:parent_group_id)
      found = {}
      queue = [[@group.id, []]]
      until queue.empty?
        parent_id, above = queue.shift
        children.fetch(parent_id, []).each do |nesting|
          next if found.key?(nesting.child_group_id)

          found[nesting.child_group_id] = [nesting.child_group.name, *above]
          queue << [nesting.child_group_id, found[nesting.child_group_id]]
        end
      end
      found
    end
  end

end
