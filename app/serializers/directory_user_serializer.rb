# frozen_string_literal: true

# One user as the directory API shows it to one OAuth app. `sub` is the
# Patchwork Labs ID, and `groups` and `roles` hold only what is linked to the
# app (see AppAccess).
#
# The app gets a field only when its scopes list a scope that gives it (see
# `directory:` in lib/oauth_scope.rb). A field that it may not have is left out,
# not null. While the directory_field_scopes flag is off, every app gets all of
# FIELDS. The age group and the patch roles always need their scope.
class DirectoryUserSerializer
  FLAG = :directory_field_scopes

  FIELDS = {
    sub: ->(user, _application) { user.p_id },
    name: ->(user, _application) { user.full_name },
    email: ->(user, _application) { user.email },
    email_verified: ->(user, _application) { user.email_verified? },
    slack_id: ->(user, _application) { user.slack_id },
    slack_member: ->(user, _application) { user.slack_member? },
    # Whether Patchwork onboarding applies to the user. A sponsored project's
    # group can waive the Patchwork Slack, and with it the code of conduct; an
    # admin can exempt one person from the code of conduct (see
    # User#code_of_conduct_required?). An app that asks for Slack membership
    # skips that check when slack_required is false.
    slack_required: ->(user, _application) { user.slack_required? },
    code_of_conduct_required: ->(user, _application) { user.code_of_conduct_required? },
    groups: ->(user, application) { AppAccess.group_slugs(user, application) },
    roles: ->(user, application) { AppAccess.role_keys(user, application) },
    active: ->(user, _application) { user.can_authenticate? },
    # Under 18, from the birthday. Krater asks for a stronger guardian check
    # before it gives a budget to a minor. False when the birthday is not
    # known yet (see User#slack_onboarding_step).
    minor: ->(user, _application) { user.minor? },
    # A Weave admin has a signed guardian form and spoke with the guardian.
    # Apps that hand out money or other risk (Krater budgets) ask for it.
    guardian_verified: ->(user, _application) { user.guardian_verified? },
    # Identity verification: needs_submission, pending, verified or
    # ineligible (see User#verification_status).
    verification_status: ->(user, _application) { user.verification_status },
    # US residency (not citizenship): true or false while a result stands,
    # null otherwise. OSPool lets only US residents use its capacity. The
    # state of residence stays in Weave.
    us_resident: ->(user, _application) { user.us_resident? },
    us_residency_checked_on: ->(user, _application) { user.us_residency_checked_on&.iso8601 },
    # The member saved demographics answers. Never the answers themselves.
    # Krater asks for it before a member's first grant application.
    demographics_answered: ->(user, _application) { DemographicsVault.answered?(user) }
  }.freeze

  # The fields that the flag takes away from an app with its current scopes.
  # `rake oauth:directory_fields` prints them.
  def self.fields_lost(application) = FIELDS.keys - OauthScope.directory_fields(application.scopes.to_a)

  def initialize(user, application)
    @user = user
    @application = application
  end

  def as_json(*)
    fields = Flipper.enabled?(FLAG) ? FIELDS.slice(*OauthScope.directory_fields(@application.scopes.to_a)) : FIELDS
    fields.transform_values { |value| value.call(@user, @application) }.merge(age_fields).merge(patch_fields)
  end

  private

  # Only for an app allowed the age scope, like the age_band claim. The key is
  # left out, not null, when the birthday is not known.
  def age_fields
    return {} unless @application.scopes.exists?("age")

    { age_band: @user.age_band }.compact
  end

  # Only for an app allowed the patches scope, like the patches claim. Quilt
  # checks a person's patch roles again before an action (see PatchRoles).
  def patch_fields
    return {} unless @application.scopes.exists?("patches")

    { patches: PatchRoles.for(@user) }
  end

end
