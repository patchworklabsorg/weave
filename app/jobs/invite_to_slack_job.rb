# frozen_string_literal: true

# Invites a member to the Patchwork Labs Slack workspace.
#
# Fires automatically once a member confirms their email, and again once a
# member adds a missing birthday. Can be re-run from the admin UI
# (with resend: true). Idempotent: if the person is already in the workspace it
# syncs their PWL ID instead of inviting again.
class InviteToSlackJob < ApplicationJob
  queue_as :default

  # requested: true when a person asked for this invite (the member on /slack,
  # or an admin). Without it, a member whose signup page brings no Slack gets
  # no invite. Every invite goes through here, so no other path can send one.
  def perform(user_id, resend: false, requested: false)
    user = User.find_by(id: user_id)
    return unless user
    return if user.slack_member?
    # Weave must know the member's age first: BirthdaysController runs this
    # job again once it does. Guardian consent does not gate the Slack.
    return if user.birthday.nil? || user.under_minimum_age?

    scenario = user.onboarding_scenario
    return unless requested || scenario.provision_slack?

    service = SlackService.new
    unless service.configured?
      Rails.logger.info "Slack not configured for invites; skipping invite for user #{user_id}"
      return
    end

    # Already linked to a Slack account that is still in the workspace (a
    # guest): an invite to their current email would make a second account if
    # the email changed.
    if user.in_slack_workspace? && service.linked_account_kept?(user.slack_id)
      Rails.logger.info "User #{user_id} is already linked to Slack account #{user.slack_id}; syncing instead of inviting"
      SyncUserToSlackJob.perform_later(user.id)
      return
    end

    # Already in the workspace? Don't re-invite (unless explicitly resending) —
    # just make sure their PWL ID is synced.
    unless resend
      existing = begin
        service.find_user_by_email(user.email)
      rescue SlackService::SlackError
        nil
      end
      if existing
        SyncUserToSlackJob.perform_later(user.id)
        return
      end
    end

    # New members join as guests, by default confined to the code-of-conduct
    # channel; they're promoted to full members once they accept the CoC.
    result = service.invite_to_workspace(
      email: user.email,
      real_name: user.full_name,
      guest: scenario.guest_tier,
      channels: service.guest_channels(scenario.guest_tier, scenario.starter_channels)
    )

    if result[:ok]
      user.update_columns(slack_invited_at: Time.current) unless result[:already_member] && user.slack_invited_at.present?
      Rails.logger.info "Slack invite #{result[:already_member] ? 'skipped (already member)' : 'sent'} for #{user.p_id}"
    else
      Rails.logger.error "Slack invite failed for #{user.p_id}: #{result[:error]}"
    end
  end

end
