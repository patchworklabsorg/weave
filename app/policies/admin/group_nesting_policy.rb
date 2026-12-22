# frozen_string_literal: true

# Groups inside groups, in the admin panel. A superadmin does it anywhere (see
# GroupNestingPolicy for the group pages).
class Admin::GroupNestingPolicy < Admin::BasePolicy
  def create? = superadmin?

  def destroy? = superadmin?

end
