# frozen_string_literal: true

# Which scopes a person may add to or remove from an OAuth app. The trust level
# of the app limits the result too, for everyone (see OauthApplicationTrust).
class OauthApplicationPolicy < ApplicationPolicy
  def allowed_scopes
    return [] unless user&.admin?

    user.superadmin? ? OauthAppScopes.assignable : OauthAppScopes.assignable - OauthScope.superadmin_scopes.map { |scope| scope.name.to_s }
  end

end
