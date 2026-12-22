# frozen_string_literal: true

# The second key of a change to a Knot. KnotChanges decides who may sign off:
# never the requester or the member.
class Admin::KnotChangeRequestPolicy < Admin::BasePolicy
  def sign_off? = admin? && KnotChanges.can_sign_off?(record, user)

  # The second person declines, or the requester withdraws.
  def decline? = admin? && (sign_off? || record.requested_by_id == user.id)

  # The requests that wait for this person: to sign off, decline or withdraw.
  class Scope < Admin::BasePolicy::Scope
    def resolve = super.select { |request| Admin::KnotChangeRequestPolicy.new(user, request).decline? }

  end

end
