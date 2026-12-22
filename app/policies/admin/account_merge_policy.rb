# frozen_string_literal: true

# Merges of duplicate accounts, for superadmins: a merge moves access from one
# account to another and can't be undone. AccountMerges.permission_errors
# decides which accounts a superadmin may merge.
class Admin::AccountMergePolicy < Admin::BasePolicy
  def index? = superadmin?

  def show? = superadmin?

  def create? = superadmin?

  def complete? = superadmin?

  def cancel? = superadmin?

  class Scope < Admin::BasePolicy::Scope
    def resolve = user&.superadmin? ? super : scope.none

  end

end
