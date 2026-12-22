# frozen_string_literal: true

# A record that every admin may open in the admin panel (groups, OAuth apps,
# services, patches). Admin::UserPolicy is stricter.
class Admin::RecordPolicy < ApplicationPolicy
  def show? = user.present? && user.admin?

  class Scope < ApplicationPolicy::Scope
    def resolve = user&.admin? ? scope.all : scope.none

  end

end
