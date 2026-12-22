# frozen_string_literal: true

# The history of the member's own account (see MemberActivity).
class ActivityController < ApplicationController
  def show
    @entries = MemberActivity.for(current_user)
  end

end
