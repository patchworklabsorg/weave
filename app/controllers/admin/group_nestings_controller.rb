# frozen_string_literal: true

# Groups inside groups, in the admin panel. Superadmin only, for the reason
# given in Admin::GroupsController.
class Admin::GroupNestingsController < Admin::BaseController
  # The actions check the exact nesting again, under the graph lock.
  before_action { authorize GroupNesting, :destroy? }
  include ChangesGroupNestings

  private

  def nestings_path = admin_group_path(@group, anchor: "nestings")

  def refusal(_query)
    if policy(GroupNesting).destroy?
      [nestings_path, "Putting groups inside groups is turned off."]
    else
      [admin_groups_path, "Only a superadmin can change groups."]
    end
  end

end
