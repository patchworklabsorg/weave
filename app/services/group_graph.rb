# frozen_string_literal: true

# Keeps group_closures and effective_group_memberships in line with
# group_memberships and group_nestings (docs/designs/nested-groups.md).
#
# Group::Membership, GroupNesting and Group run each save and destroy inside
# .mutate! (see Writes), so callers write those models as usual. Call .mutate!
# around several writes that belong together, such as a move of a group from
# one parent to another: access is then compared once, before and after.
#
# One advisory lock serializes the writes. It is held until the transaction
# commits. The derived rows change in the same transaction, so a reader never
# sees a membership without its effect.
#
# A user who lost a group gets a RevokeLostAppAccessJob after the commit. The
# end of a direct membership counts as a loss even when a nested group still
# reaches the user, because waivers and patch roles belong to direct members.
#
# update_all, delete_all and the like skip all of this, so never use them on
# these tables (spec/security/group_graph_writes_spec.rb looks for them).
module GroupGraph
  Error = Class.new(StandardError)

  # The most groups in one chain, from the lowest child to the top parent.
  MAX_LEVELS = 6
  LOCK_KEY = 294_294

  # One row of effective_group_memberships that the rebuild had to write, or
  # with no user_id a group whose rows in group_closures were wrong.
  # kind: :insert, :update or :delete. lost: the user lost something.
  Change = Data.define(:kind, :id, :user_id, :group_id, :expires_at, :direct, :lost)

  # What the open .mutate! touched.
  Batch = Struct.new(:user_ids, :graph) do
    def add(user_ids, graph)
      self.user_ids |= user_ids
      self.graph ||= graph
    end
  end

  # The callback object of the three models. A membership touches one user.
  # A nesting or a group touches the graph.
  module Writes
    module_function

    def around_save(record, &) = GroupGraph.mutate!(**touched(record), &)

    def around_destroy(record, &) = GroupGraph.mutate!(**touched(record), &)

    def around_create(record, &) = GroupGraph.mutate!(**touched(record), &)

    def around_update(record, &) = GroupGraph.mutate!(**touched(record), &)

    # acts_as_paranoid calls this one for :recover.
    def around(record, &) = GroupGraph.mutate!(**touched(record), &)

    def touched(record)
      return { graph: true } unless record.is_a?(Group::Membership)

      { user_ids: [record.user_id, record.user_id_in_database].compact.uniq }
    end
  end

  class << self
    # Runs the block, then rebuilds what it touched. Returns the block's value.
    def mutate!(user_ids: [], graph: false, &)
      if (batch = current)
        batch.add(user_ids, graph)
        return yield
      end

      batch = Batch.new(user_ids, graph)
      # A savepoint: a caller that rescues an Error keeps none of the change.
      ApplicationRecord.transaction(requires_new: true) do
        lock!
        result = with_current(batch, &)
        check_nestings! if batch.graph
        ancestor_ids = batch.graph ? rebuild_closures! : []
        revoke_lost_access(rebuild_memberships!(user_ids: batch.user_ids, group_ids: ancestor_ids))
        result
      end
    end

    # Rebuilds everything, and returns the rows that were wrong. They come
    # from a write that went around .mutate!, which can also leave a nesting
    # that breaks a rule: it is removed, so it can't stop the repair.
    def rebuild_all!
      ApplicationRecord.transaction do
        lock!
        bad_nestings.delete_all
        closures = rebuild_closures!.map do |group_id|
          Change.new(kind: :closure, id: nil, user_id: nil, group_id:, expires_at: nil, direct: nil, lost: false)
        end
        changes = rebuild_memberships!
        revoke_lost_access(changes)
        closures + changes
      end
    end

    # Call it first in a transaction that locks other rows before it writes a
    # membership, so that two such transactions never wait for each other.
    def lock! = connection.execute("SELECT pg_advisory_xact_lock(#{LOCK_KEY})")

    private

    def connection = ApplicationRecord.connection

    def current = ActiveSupport::IsolatedExecutionState[:group_graph_batch]

    def with_current(batch)
      ActiveSupport::IsolatedExecutionState[:group_graph_batch] = batch
      yield
    ensure
      ActiveSupport::IsolatedExecutionState[:group_graph_batch] = nil
    end

    # Weave has a few dozen groups, so the closure is always built whole.
    # Returns the ids of the groups that contain something else than before.
    def rebuild_closures!
      before = GroupClosure.pluck(:ancestor_id, :descendant_id, :depth)
      after = connection.select_rows(CLOSURE_SQL)
      check_depth!(after)
      after = after.map { |ancestor_id, descendant_id, depth, _longest| [ancestor_id, descendant_id, depth] }

      stale = before - after
      missing = after - before
      stale.each { |ancestor_id, descendant_id, _depth| GroupClosure.where(ancestor_id:, descendant_id:).delete_all }
      GroupClosure.insert_all!(missing.map { |row| %i[ancestor_id descendant_id depth].zip(row).to_h }) if missing.any? # rubocop:disable Rails/SkipsModelValidations
      (stale + missing).map(&:first).uniq
    end

    # GroupNesting and Group check the same rules for a form message. This one
    # runs under the lock, so two changes at once can't break them together.
    def check_nestings!
      return if bad_nestings.none?

      raise Error, "An access group can't go inside a team, and nothing goes inside a system or a deleted group."
    end

    def bad_nestings
      GroupNesting.where(id: GroupNesting.joins("JOIN groups child ON child.id = child_group_id JOIN groups parent ON parent.id = parent_group_id")
                                         .where(BAD_NESTING_SQL).select(:id))
    end

    # The walk stops one step past the limit, so a cycle ends up here too.
    def check_depth!(rows)
      cycle = rows.any? { |ancestor_id, descendant_id, _depth, longest| ancestor_id == descendant_id && longest.positive? }
      raise Error, "A group can't be inside itself." if cycle
      return if rows.none? { |row| row.last >= MAX_LEVELS }

      raise Error, "Groups can be nested #{MAX_LEVELS} levels deep at most."
    end

    # Rebuilds the rows of the given users and of the given groups, or every
    # row when neither is given.
    def rebuild_memberships!(user_ids: nil, group_ids: nil)
      changes = membership_changes(user_ids, group_ids)
      deletes, writes = changes.partition { |change| change.kind == :delete }
      EffectiveGroupMembership.where(id: deletes.map(&:id)).delete_all if deletes.any?
      writes.each_slice(1000) do |slice|
        EffectiveGroupMembership.upsert_all( # rubocop:disable Rails/SkipsModelValidations
          slice.map { |change| change.to_h.slice(:user_id, :group_id, :expires_at, :direct) }, unique_by: %i[user_id group_id]
        )
      end
      changes
    end

    def membership_changes(user_ids, group_ids)
      return [] if user_ids&.empty? && group_ids&.empty?

      whole = user_ids.nil? && group_ids.nil?
      sql = ApplicationRecord.sanitize_sql([CHANGES_SQL, { whole:, user_ids: user_ids.presence || [nil], group_ids: group_ids.presence || [nil] }])
      connection.select_all(sql).cast_values.map do |id, user_id, group_id, was_direct, desired, expires_at, direct|
        kind = if id.nil? then :insert
               elsif desired then :update
               else :delete
               end
        lost = kind == :delete || (kind == :update && was_direct && !direct)
        Change.new(kind:, id:, user_id:, group_id:, expires_at:, direct:, lost:)
      end
    end

    def revoke_lost_access(changes)
      user_ids = changes.select(&:lost).map(&:user_id).uniq
      return if user_ids.empty?

      ActiveRecord.after_all_transactions_commit do
        user_ids.each { |user_id| RevokeLostAppAccessJob.perform_later(user_id:) }
      end
    end

  end

  BAD_NESTING_SQL = <<~SQL.squish.freeze
    parent.kind = 'system' OR parent.deleted_at IS NOT NULL OR child.deleted_at IS NOT NULL
    OR (child.purpose = 'access' AND parent.purpose = 'team')
  SQL

  # Walks up from every live group. The depth is the shortest way, and
  # `longest` is the longest one, which the limit applies to.
  CLOSURE_SQL = <<~SQL.squish.freeze
    WITH RECURSIVE walk AS (
      SELECT id AS ancestor_id, id AS descendant_id, 0 AS depth FROM groups WHERE deleted_at IS NULL
      UNION
      SELECT nesting.parent_group_id, walk.descendant_id, walk.depth + 1
      FROM walk
      JOIN group_nestings nesting ON nesting.child_group_id = walk.ancestor_id
      JOIN groups parent ON parent.id = nesting.parent_group_id AND parent.deleted_at IS NULL
      WHERE walk.depth < #{MAX_LEVELS}
    )
    SELECT ancestor_id, descendant_id, MIN(depth), MAX(depth) FROM walk GROUP BY ancestor_id, descendant_id
  SQL

  # The rows that differ between the table and what it must hold. An expired
  # membership stays in until ExpireGroupMembershipsJob removes it: readers
  # check expires_at, and its removal is what starts the revocation.
  CHANGES_SQL = <<~SQL.squish.freeze
    WITH desired AS (
      SELECT membership.user_id, closure.ancestor_id AS group_id,
             CASE WHEN BOOL_OR(membership.expires_at IS NULL) THEN NULL ELSE MAX(membership.expires_at) END AS expires_at,
             BOOL_OR(closure.depth = 0) AS direct
      FROM group_memberships membership
      JOIN group_closures closure ON closure.descendant_id = membership.group_id
      WHERE :whole OR membership.user_id IN (:user_ids) OR closure.ancestor_id IN (:group_ids)
      GROUP BY membership.user_id, closure.ancestor_id
    ), actual AS (
      SELECT * FROM effective_group_memberships
      WHERE :whole OR user_id IN (:user_ids) OR group_id IN (:group_ids)
    )
    SELECT actual.id, COALESCE(actual.user_id, desired.user_id) AS user_id,
           COALESCE(actual.group_id, desired.group_id) AS group_id,
           actual.direct AS was_direct, desired.user_id IS NOT NULL AS desired,
           desired.expires_at, desired.direct
    FROM actual FULL OUTER JOIN desired ON desired.user_id = actual.user_id AND desired.group_id = actual.group_id
    WHERE actual.id IS NULL OR desired.user_id IS NULL
       OR actual.direct <> desired.direct OR actual.expires_at IS DISTINCT FROM desired.expires_at
  SQL
end
