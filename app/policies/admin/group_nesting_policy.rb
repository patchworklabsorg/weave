# frozen_string_literal: true

# Groups inside groups, in the admin panel. A superadmin does it anywhere. New
# nestings wait for the group_nesting flag, but a superadmin can always take a
# group out (see GroupNestingPolicy, for the group pages).
class Admin::GroupNestingPolicy < Admin::BasePolicy
  def create? = superadmin? && Flipper.enabled?(:group_nesting, user)

  def destroy? = superadmin?

end
