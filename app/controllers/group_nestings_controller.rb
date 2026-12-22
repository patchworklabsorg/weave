# frozen_string_literal: true

# A group manager puts their teams inside each other (see
# GroupNestingPolicy). It can give access, so an admin who impersonates a
# manager can't do it for them.
class GroupNestingsController < ApplicationController
  include ChangesGroupNestings
  before_action :refuse_while_impersonating

  private

  def nestings_path = group_path(@group, anchor: "nestings")

  def refuse_while_impersonating
    return unless impersonating?

    redirect_to group_path(params[:group_id]), alert: "You can't change groups while impersonating a user."
  end

end
