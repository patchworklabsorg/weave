# frozen_string_literal: true

# Deletion requests, for the identity team. DeletionReview decides who may
# review one: never their own, or one of a user at or above their level.
class Admin::DeletionRequestPolicy < Admin::BasePolicy
  def index? = identity_team?

  def show? = identity_team?

  def review? = identity_team? && DeletionReview.can_review?(user, record)

  def approve? = review?

  def reject? = review?

  def rerun? = review?

  class Scope < Admin::BasePolicy::Scope
    def resolve = user&.identity_team ? super : scope.none

  end

end
