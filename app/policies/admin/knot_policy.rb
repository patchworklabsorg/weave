# frozen_string_literal: true

# The Knot pages (see Knot and KnotChanges). The people who sign off two-key
# requests open the queue. Only the identity team opens a Knot.
class Admin::KnotPolicy < Admin::BasePolicy
  def index? = admin? && (user.identity_team || user.is_board || KnotGrants.any_patch_lead?(user))

  def show? = identity_team?

  def request_blacklist? = show?

  def request_name_change? = show?

end
