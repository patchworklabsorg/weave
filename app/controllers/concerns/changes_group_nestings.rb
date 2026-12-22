# frozen_string_literal: true

# Puts a group inside @group, takes it out, or moves it from @group to another
# parent. The admin panel and the member pages differ only in where they send
# the browser (#nestings_path). GroupNestingPolicy decides who may do it.
module ChangesGroupNestings
  extend ActiveSupport::Concern

  included do
    before_action :set_group
    after_action :verify_authorized
    rescue_from GroupGraph::Error, ActiveRecord::RecordInvalid do |error|
      redirect_to nestings_path, alert: error.message.delete_prefix("Validation failed: ")
    end
  end

  def create
    nesting = @group.child_nestings.build(child_group: named_group(:child_id), created_by: current_user)
    authorize nesting

    nesting.save!
    redirect_to nestings_path, notice: "#{nesting.child_group.name} is inside #{@group.name} now."
  end

  # One change of the graph, so people who keep their access through the move
  # keep their app sessions too (see GroupGraph).
  def update
    nesting = @group.child_nestings.find_by_public_param!(params[:id])
    authorize nesting, :destroy?
    moved = GroupNesting.new(child_group: nesting.child_group, parent_group: named_group(:parent_id), created_by: current_user)
    authorize moved, :create?

    GroupGraph.mutate!(graph: true) do
      nesting.destroy!
      moved.save!
    end
    redirect_to nestings_path, notice: "#{moved.child_group.name} moved from #{@group.name} to #{moved.parent_group.name}."
  end

  def destroy
    nesting = @group.child_nestings.find_by_public_param!(params[:id])
    authorize nesting

    nesting.destroy!
    redirect_to nestings_path, notice: "#{nesting.child_group.name} is no longer inside #{@group.name}."
  end

  private

  def set_group
    @group = Group.find_by!(slug: params[:group_id])
  end

  def named_group(key) = Group.find_by_public_param!(params.require(key))

end
