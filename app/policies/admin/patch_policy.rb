# frozen_string_literal: true

# Patches in the admin panel. Any admin may look. Only a superadmin changes a
# patch or its roles: apps such as Quilt read the roles, so a role can open a
# patch's finance data. Nobody deletes a patch (see Admin::PatchesController).
class Admin::PatchPolicy < Admin::BasePolicy
  def index? = admin?

  def show? = admin?

  def create? = superadmin?

  def update? = superadmin?

  # Adding, renaming and deleting a role, and giving it to someone.
  def manage_roles? = superadmin?

  # Any admin takes a role away from someone, so access is quick to remove.
  def remove_role_assignment? = admin?

end
