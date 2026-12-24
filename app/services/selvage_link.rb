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
    # nil as well when the registry names no Selvage for this environment.
    #
    # The origin comes from the command bar registry, which is also the list of
    # origins a result row may link to. A hardcoded host agrees with it in
    # production and staging and not in development, where Selvage is on
    # localhost: the row would then be dropped by the bar without a word, which
    # is exactly what the adoption checklist asks a developer to look for.
    # Staging IDs exist only in Weave staging, which Selvage staging reads.
    def url_for(user, env: ENV)
      return if user.slack_id.blank?

      origin = CommandBar.origin_for("selvage", CommandBar.environment(env))
      return if origin.blank?

      "#{origin}/admin/members/weave/#{user.p_id}"
    end

  end
end
