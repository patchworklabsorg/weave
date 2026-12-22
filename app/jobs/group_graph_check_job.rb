# frozen_string_literal: true

# Rebuilds the derived group tables from scratch each night (see GroupGraph).
# It should find nothing. A row it had to repair means that some code wrote
# group_memberships or group_nestings around GroupGraph.mutate!, which is a
# bug. The repair stays, and the job fails on purpose: a failed job stays in
# /admin/jobs with its message until a person looks at it.
class GroupGraphCheckJob < ApplicationJob
  Drift = Class.new(StandardError)

  queue_as :low

  def perform
    changes = GroupGraph.rebuild_all!
    return if changes.empty?

    rows = changes.first(20).map { |change| "#{change.kind} user_id=#{change.user_id} group_id=#{change.group_id}" }
    raise Drift, "Repaired #{changes.size} effective group memberships: #{rows.join(', ')}"
  end

end
