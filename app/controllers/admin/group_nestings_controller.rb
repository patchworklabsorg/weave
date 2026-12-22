# frozen_string_literal: true

# Groups inside groups, in the admin panel. Superadmin only, for the reason
# given in Admin::GroupsController.
class Admin::GroupNestingsController < Admin::BaseController
  before_action :require_superadmin
  include ChangesGroupNestings

  private

  def nestings_path = admin_group_path(@group, anchor: "nestings")

  def require_superadmin
    return if current_user.superadmin?

    redirect_to admin_groups_path, alert: "Only a superadmin can change groups."
  end

end
