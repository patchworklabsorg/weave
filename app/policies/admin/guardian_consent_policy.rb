# frozen_string_literal: true

# The review queue for guardian consents with a flag. Any admin sees the
# queue, and marks a consent as checked for a user they may manage. The
# consents on a user's page follow Admin::UserPolicy.
class Admin::GuardianConsentPolicy < Admin::BasePolicy
  def index? = admin?

  def review? = record.user.present? && Admin::UserPolicy.new(user, record.user).manage?

end
