# frozen_string_literal: true

# The link from a Weave user to their page in Selvage, the Slack moderation
# tool: shushes, bans, cases, alt links and audit events.
#
# These rules only decide who sees the link. Selvage reads the same two groups
# and checks the role again on its side.
module SelvageLink
  GROUP_SLUGS = %w[selvage-moderators selvage-admins].freeze

  class << self
    def visible_to?(viewer) = viewer.groups.exists?(slug: GROUP_SLUGS)

    # nil for a user with no Slack account: Selvage knows members by Slack ID.
    # The link holds that ID, not the Weave ID, because the directory API gives
    # Selvage no answer for a user who may not use the Selvage app (AppAccess).
    def url_for(user, env: ENV)
      return if user.slack_id.blank?

      "https://#{host(env)}/admin/members/#{ERB::Util.url_encode(user.slack_id)}"
    end

    private

    # Weave staging uses the sandbox Slack workspace, like Selvage staging.
    def host(env) = Weave.staging?(env) ? "selvage-staging.patchworklabs.org" : "selvage.patchworklabs.org"

  end
end
