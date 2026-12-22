# frozen_string_literal: true

# Groups in the admin panel. Any admin may look. Only a superadmin changes
# them, because a membership gives access to OAuth apps. System groups follow
# user attributes, so nobody changes one by hand.
class Admin::GroupPolicy < Admin::BasePolicy
  def index? = admin?

  def show? = admin?

  def create? = superadmin?

  def update? = superadmin? && record.editable?

  def destroy? = update?

  def manage_members? = update?

  # Also on system groups: a grant can let someone see one or link it to an app.
  def manage_grants? = superadmin?

end
