# frozen_string_literal: true

# Which users an admin may open in the admin panel: themselves and everyone
# UserAdminPermissions#view? allows. The Scope is the same rule in SQL
# (spec/policies/admin_policies_spec.rb compares the two for every role).
class Admin::UserPolicy < Admin::RecordPolicy
  def show? = super && UserAdminPermissions.new(user, record).view?

  class Scope < Admin::RecordPolicy::Scope
    def resolve
      return super if user.nil? || !user.admin? || user.owner?

      super.where(role: User.roles.values.select { |rank| rank < User.roles.fetch(user.role) })
           .or(super.where(id: user.id))
    end

  end

end
