# frozen_string_literal: true

# Linking a group to an app, naming it for the app, and unlinking it. It takes
# both sides: the person owns the app, and has the link_apps permission on the
# group. Grants to one user stay with superadmins, in the admin panel.
class ApplicationAccessGrantPolicy < ApplicationPolicy
  def create?
    record.grantee.is_a?(Group) && AppAccessPolicy.new(user, record.application).show? &&
      GroupPermissions.can?(user, :link_apps, record.grantee)
  end

  def update? = create?

  def destroy? = create?

end
