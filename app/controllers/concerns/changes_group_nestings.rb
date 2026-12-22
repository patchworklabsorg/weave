# frozen_string_literal: true

# Puts a group inside @group, takes it out, or moves it from @group to another
# parent. The admin panel and the member pages differ only in where they send
# the browser (#nestings_path) and in the policy: Admin::GroupNestingPolicy or
# GroupNestingPolicy.
#
# Each action loads, authorizes and writes under the lock of GroupGraph, so a
# change that someone else makes at the same time can't slip past the policy.
module ChangesGroupNestings
  extend ActiveSupport::Concern

  included do
    after_action :verify_authorized
    rescue_from GroupGraph::Error, ActiveRecord::RecordInvalid do |error|
      redirect_to nestings_path, alert: error.message.delete_prefix("Validation failed: ")
    end
  end

  def create
    nesting = change_graph do
      @group.child_nestings.build(child_group: named_group(:child_id), created_by: current_user).tap do |added|
        authorize added
        added.save!
      end
    end
    redirect_to nestings_path, notice: "#{nesting.child_group.name} is inside #{@group.name} now."
  end

  # One change of the graph, so people who keep their access through the move
  # keep their app sessions too.
  def update
    moved = change_graph do
      nesting = authorize(named_nesting, :destroy?)
      GroupNesting.new(child_group: nesting.child_group, parent_group: named_group(:parent_id), created_by: current_user).tap do |added|
        authorize added, :create?
        nesting.destroy!
        added.save!
      end
    end
    redirect_to nestings_path, notice: "#{moved.child_group.name} moved from #{@group.name} to #{moved.parent_group.name}."
  end

  def destroy
    nesting = change_graph { authorize(named_nesting).destroy! }
    redirect_to nestings_path, notice: "#{nesting.child_group.name} is no longer inside #{@group.name}."
  end

  private

  def change_graph
    GroupGraph.mutate!(graph: true) do
      @group = Group.find_by!(slug: params[:group_id])
      yield
    end
  end

  def named_group(key) = Group.find_by_public_param!(params.require(key))

  def named_nesting = @group.child_nestings.find_by_public_param!(params[:id])

end
