# frozen_string_literal: true

# Ends every authorization of an OAuth app at once: its access tokens, their
# refresh tokens, and the codes that are not exchanged yet. Members must
# authorize the app again.
module OauthAuthorizations
  # Returns the number of members who had a live token.
  def self.revoke_all!(application)
    now = Time.current
    application.with_lock do
      live = application.access_tokens.where(revoked_at: nil)
      members = live.where.not(resource_owner_id: nil).distinct.count(:resource_owner_id)
      live.update_all(revoked_at: now) # rubocop:disable Rails/SkipsModelValidations
      application.access_grants.where(revoked_at: nil).update_all(revoked_at: now) # rubocop:disable Rails/SkipsModelValidations
      members
    end
  end
end
