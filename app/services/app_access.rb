# frozen_string_literal: true

# Who may use which OAuth app.
#
# An app's access_policy is "everyone" (any user who can sign in) or
# "restricted" (only users with a matching ApplicationAccessGrant or a role in
# the app, directly or through a group they are in, nested groups included). Any value other than "everyone"
# counts as restricted, so a bad value fails closed.
#
# There is no admin bypass: an admin needs a grant like anyone else.
#
# A user who has not accepted the code of conduct may use no app, open or
# restricted. An admin can opt out an app (requires_code_of_conduct) or a user
# (code_of_conduct_exempt).
#
# A sponsored project can waive the code of conduct for its members (see
# User#code_of_conduct_required?).
#
# An app with `email_domains` (Google Workspace) also needs the user to have a
# confirmed address on one of those domains. That address becomes the app's
# `email` claim (see .email_for).
#
# Nobody under User::MINIMUM_AGE may use any app. There is no opt-out.
#
# The same goes for a member under 18 without a parent or guardian's consent
# (see GuardianConsent). An admin can opt out an app
# (requires_guardian_consent), or record consent given on paper.
#
# An app that gives program resources (compute, servers, grant money) can opt
# in to identity verification (requires_verification, off by default). Then
# only members whose User#verification_status is "verified" may use it. The
# community is never gated this way.
#
# Every place that hands out or honors a user's token asks this module:
# the authorize endpoint, the token endpoint (code exchange and refresh),
# introspection, and userinfo. Checking at consent alone is not enough,
# because a refresh token would keep working after access is removed. A SAML
# app gets one answer for each sign-in, from Saml::SsoController, which asks
# this module too.
module AppAccess
  Decision = Data.define(:permitted, :reason, :groups, :roles) do
    alias_method :permitted?, :permitted

    def to_s
      case reason
      when :open then "Open to everyone"
      when :direct then "Direct grant"
      when :group then "Member of #{groups.map(&:name).to_sentence}"
      when :role then "Holds the #{roles.map(&:name).to_sentence} role"
      when :no_user then "No user"
      when :code_of_conduct then "Has not accepted the Code of Conduct"
      when :under_minimum_age then "Under #{User::MINIMUM_AGE}, the minimum age"
      when :guardian_consent then "Under 18 without a parent or guardian's consent"
      when :email_domain then "No confirmed address on the app's email domains"
      when :verification then "Has not passed identity verification"
      else "No grant for this user or their groups"
      end
    end
  end

  class << self
    def permitted?(user, application) = explain(user, application).permitted?

    def explain(user, application)
      decision = grant_decision(user, application)
      return decision unless decision.permitted?
      return decision(false, :email_domain) if user.present? && email_domain_required?(application) && email_for(user, application).nil?

      decision
    end

    def email_domain_required?(application) = Array(application.email_domains).compact_blank.any?

    # The address the app sees as `email`. For an app with email_domains it
    # is the user's confirmed address on one of them, the primary address
    # first; nil when the user has none. For other apps it is users.email.
    def email_for(user, application)
      return user.email unless application && email_domain_required?(application)

      domains = application.email_domains.map { |domain| domain.to_s.downcase.delete_prefix("@") }
      on_domain = ->(address) { domains.include?(address.to_s.downcase.split("@").last) }

      return user.email if user.email_verified? && on_domain.call(user.email)

      user.email_addresses.confirmed.order(:created_at).pluck(:email).find(&on_domain)
    end

    def grant_decision(user, application)
      return decision(false, :under_minimum_age) if user&.under_minimum_age?
      return decision(false, :guardian_consent) if guardian_consent_missing?(user, application)
      return decision(false, :verification) if verification_missing?(user, application)
      return decision(false, :code_of_conduct) if code_of_conduct_missing?(user, application)
      return decision(true, :open) unless restricted?(application)
      return decision(false, :no_user) if user.nil?

      grants = ApplicationAccessGrant.for_application(application)
      return decision(true, :direct) if grants.exists?(grantee: user)

      groups = user.effective_groups.where(id: grants.where(grantee_type: "Group").select(:grantee_id)).order(:name).to_a
      return decision(true, :group, groups:) if groups.any?

      roles = ApplicationRole.for_application(application).held_by(user).order(:name).to_a
      return decision(true, :role, roles:) if roles.any?

      decision(false, :no_grant)
    end

    def restricted?(application) = application.access_policy != "everyone"

    # The app asks for the code of conduct, the user's project asks for it
    # (see User#code_of_conduct_required?), and the user has not accepted it.
    def code_of_conduct_missing?(user, application)
      user.present? && application.requires_code_of_conduct && user.slack_coc_accepted_at.nil? &&
        user.code_of_conduct_required?
    end

    def guardian_consent_missing?(user, application)
      user.present? && application.requires_guardian_consent && user.guardian_consent_missing?
    end

    def verification_missing?(user, application)
      user.present? && application.requires_verification && !user.identity_verified?
    end

    # Groups linked to an app by an access grant or a role assignment. These
    # are the only groups the app may see (the `groups` claim, the directory).
    def linked_groups(application)
      granted = ApplicationAccessGrant.for_application(application).where(grantee_type: "Group").select(:grantee_id)
      assigned = ApplicationRoleAssignment.for_application(application).where(assignee_type: "Group").select(:assignee_id)
      Group.where(id: granted).or(Group.where(id: assigned))
    end

    # What the app sees for the user's groups that are linked to it, sorted: the
    # slugs, or the app's own names (see AppGroupName). A group counts when the
    # user is in it or in a group inside it.
    def group_slugs(user, application)
      groups = user.effective_groups.where(id: linked_groups(application).select(:id))
      return groups.order(:slug).pluck(:slug) unless application.uses_group_claim_names

      application.app_group_names.where(group_id: groups.select(:id)).order(:claim_name).pluck(:claim_name)
    end

    # The linked group that the app calls `name` in the groups claim.
    def linked_group(application, name)
      groups = linked_groups(application)
      return groups.find_by(slug: name) unless application.uses_group_claim_names

      groups.find_by(id: application.app_group_names.where(claim_name: name).select(:group_id))
    end

    # Keys of the app's roles that the user holds, sorted.
    def role_keys(user, application)
      ApplicationRole.for_application(application).held_by(user).order(:key).pluck(:key)
    end

    # Whether a token may still be used: its user can sign in and may use the
    # app it was issued to. A token with no user (client_credentials) involves
    # no user access, so it passes. A third-party app never uses a token with a
    # scope it may not have, such as one issued while the app became
    # third-party (see OauthApplicationTrust).
    def token_usable?(token)
      return false if token.application&.third_party? && OauthAppScopes.refused_for_third_party(token.scopes.to_a).any?
      return true if token.resource_owner_id.nil?

      user = User.find_by(id: token.resource_owner_id)
      return false if user.nil?

      application = token.application
      application.nil? ? user.can_authenticate? : usable?(user, application)
    end

    # Whether the user can sign in at all and may use the app. `permitted?`
    # alone is true for a locked account on an app that is open to everyone.
    def usable?(user, application) = user.can_authenticate? && permitted?(user, application)

    private

    def decision(permitted, reason, groups: [], roles: []) = Decision.new(permitted:, reason:, groups:, roles:)

  end
end
