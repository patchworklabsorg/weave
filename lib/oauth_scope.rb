# frozen_string_literal: true

# The OAuth scopes: the one place that says what each scope is called, what it
# gives an app, and what the user sees before they agree. Doorkeeper keeps the
# mechanics (grants, tokens, PKCE). These read the registry:
#
# - config/initializers/doorkeeper.rb: which scopes exist, and which are for
#   users or for an app's own token.
# - config/initializers/doorkeeper_openid_connect.rb: the claims in the ID
#   token, the userinfo response and `claims_supported`.
# - The consent page: the title, the icon and the values the app receives.
# - The scopes hint on the admin application forms.
# - DirectoryUserSerializer: the fields the directory API sends to an app.
#
# A claim always belongs to a consent field, and the page shows the value of the
# field's first claim. The field's other claims are not on the page, so they may
# only say the same thing in another form (given_name next to name). Give a claim
# that says something new its own field.
# spec/lib/oauth_scope_spec.rb lists the claims that are not shown.
#
# The initializers require this file by hand, so Zeitwerk ignores it (see
# config/application.rb). Name app classes only inside the lambdas, and restart
# the server after an edit.
class OauthScope
  # One line on the consent page.
  #
  # claims: claim name => ->(user, application) { value }. The first one names
  # the field and is the value on the page. The others say the same thing in
  # another form.
  # format: turns the first claim's value into what a person reads. Not called
  # for nil.
  Field = Data.define(:label, :claims, :format) do
    def key = claims.keys.first

    def value(user, application)
      raw = claims[key].call(user, application)
      raw.nil? || format.nil? ? raw : format.call(raw)
    end
  end

  Consent = Data.define(:scope, :values)

  attr_reader :name, :title, :description, :icon, :includes

  # includes: names of other scopes that this one stands for. It gives all of
  # their fields and claims.
  # directory: the fields of the directory API that an app gets when its scopes
  # field lists this scope (see DirectoryUserSerializer).
  # superadmin: only a superadmin may add the scope to an app or remove it (see
  # Admin::OauthApplicationsController), because it shows the app more than its
  # own users and tokens.
  def initialize(name, title:, description:, icon: nil, fields: [], includes: [], directory: [], app: false, superadmin: false)
    @name = name
    @title = title
    @description = description
    @icon = icon
    @own_fields = fields
    @includes = includes
    @own_directory_fields = directory
    @app = app
    @superadmin = superadmin
  end

  # For an app's own `client_credentials` token. A user can't grant it.
  def app? = @app

  def superadmin? = @superadmin

  def fields = (includes.flat_map { |name| self.class.fetch(name).fields } + @own_fields).uniq(&:key)

  def directory_fields = includes.flat_map { |name| self.class.fetch(name).directory_fields } + @own_directory_fields

  def self.field(label, format: nil, **claims) = Field.new(label:, claims:, format:)
  private_class_method :field

  # `sub` is the Weave ID (PWL\d[0-9A-F]{9}, SPWL on staging). Clients
  # allowlist on it, so it MUST NOT change to the primary key.
  SUBJECT = ->(user, _application) { user.p_id }

  # The gem puts `sub` in every ID token and userinfo response, whatever the
  # scopes. Both scopes that open those show it.
  WEAVE_ID = field("Weave ID", sub: SUBJECT)

  VERIFICATION_LABELS = {
    "needs_submission" => "Not verified", "pending" => "In progress",
    "verified" => "Verified", "ineligible" => "Not eligible"
  }.freeze

  AGE_BAND_LABELS = { "under_13" => "Under 13", "13_17" => "13 to 17", "18_plus" => "18 or older" }.freeze

  # In the order the consent page shows them. A composite scope comes before the
  # scopes it includes, so a request for both shows each value one time, under
  # the composite scope.
  ALL = [
    new(:openid,
        title: "Weave account", icon: :fingerprint,
        description: "Confirm who you are with your Weave account",
        fields: [WEAVE_ID]),

    new(:basic_info,
        title: "Basic information", icon: :id_card,
        description: "See your profile and your email address",
        includes: %i[profile email]),

    # `pronouns` is not a standard OIDC claim. Omitted when unset.
    new(:profile,
        title: "Profile", icon: :user,
        description: "See your name, username and pronouns",
        directory: %i[name],
        fields: [
          WEAVE_ID,
          field("Name",
                name: ->(user, _application) { user.full_name },
                given_name: ->(user, _application) { user.first_name },
                family_name: ->(user, _application) { user.last_name }),
          field("Username", preferred_username: ->(user, _application) { user.username }),
          field("Pronouns", pronouns: ->(user, _application) { user.pronouns }),
          field("Last updated",
                updated_at: ->(user, _application) { user.updated_at.to_i },
                format: ->(seconds) { Time.zone.at(seconds) })
        ]),

    # An app with email_domains gets the user's confirmed address on one of
    # those domains instead of the primary address. AppAccess refuses users without such an address, so it is never nil here
    # for those apps. See AppAccess.email_for.
    new(:email,
        title: "Email address", icon: :mail,
        description: "See your email address",
        directory: %i[email email_verified],
        fields: [
          field("Email",
                email: ->(user, application) { AppAccess.email_for(user, application) },
                email_verified: lambda { |user, application|
                  application && AppAccess.email_domain_required?(application) ? true : user.email_verified?
                })
        ]),

    # There is no phone verification flow yet, so phone_number_verified is
    # always false. Do not make it truthy until one exists: relying parties
    # treat it as proof.
    new(:phone,
        title: "Phone number", icon: :phone,
        description: "See your phone number",
        fields: [
          field("Phone",
                phone_number: ->(user, _application) { user.phone_number },
                phone_number_verified: ->(_user, _application) { false })
        ]),

    new(:admin,
        title: "Admin access", icon: :shield,
        description: "Perform administrative actions on your behalf",
        fields: [field("Weave admin", admin: ->(user, _application) { user.admin? })]),

    # slack_member is full membership of the Patchwork Labs Slack: in the
    # workspace as a regular member (not a guest) with the code of conduct
    # accepted. A user can sign in while it is false; each client decides what
    # to allow. Guests have a slack_id too, so a client checks slack_member
    # before it invites the ID to channels. slack_id is omitted before they join.
    new(:slack,
        title: "Slack membership", icon: :message_square,
        description: "See your Patchwork Labs Slack membership and Slack ID",
        directory: %i[slack_id slack_member slack_required code_of_conduct_required],
        fields: [
          field("Full member", slack_member: ->(user, _application) { user.slack_member? }),
          field("Slack ID", slack_id: ->(user, _application) { user.slack_id })
        ]),

    # Slugs of the user's groups that are linked to this app by an access grant
    # or a role assignment (see AppAccess.linked_groups). Groups not linked to
    # the app are left out, so an app never learns the full list of group names.
    new(:groups,
        title: "Groups", icon: :users,
        description: "See which of your Weave groups apply to this app",
        directory: %i[groups],
        fields: [field("Groups", groups: ->(user, application) { AppAccess.group_slugs(user, application) })]),

    # Keys of the roles this app defined that the user holds, directly or
    # through a group (see ApplicationRole).
    new(:roles,
        title: "Roles", icon: :key_round,
        description: "See your roles in this app",
        directory: %i[roles],
        fields: [field("Roles", roles: ->(user, application) { AppAccess.role_keys(user, application) })]),

    # One of needs_submission, pending, verified or ineligible (see
    # User#verification_status). Derived each time, never stored. Holds no value
    # from the ID.
    new(:verification,
        title: "Identity verification", icon: :badge_check,
        description: "See if you passed identity verification (not your ID details)",
        directory: %i[verification_status],
        fields: [
          field("Status",
                verification_status: ->(user, _application) { user.verification_status },
                format: ->(status) { VERIFICATION_LABELS.fetch(status) })
        ]),

    # US residency, not citizenship (see ResidencyFlow): true or false while a
    # result stands, omitted otherwise. The state of residence is never sent.
    new(:residency,
        title: "US residency", icon: :map_pin,
        description: "See if you live in the US, and when Weave checked it (not your address)",
        directory: %i[us_resident us_residency_checked_on],
        fields: [
          field("Lives in the US", us_resident: ->(user, _application) { user.us_resident? }),
          field("Checked on",
                us_residency_checked_on: ->(user, _application) { user.us_residency_checked_on&.iso8601 },
                format: ->(date) { Date.iso8601(date) })
        ]),

    # The age group from the birthday (see User#age_band). Omitted when Weave
    # has no birthday. Patches check their own age rules with it. The birthday
    # itself is never sent.
    new(:age,
        title: "Age group", icon: :cake,
        description: "See your age group: under 13, 13 to 17, or 18 and older (not your birthday)",
        directory: %i[age_band minor],
        fields: [
          field("Age group",
                age_band: ->(user, _application) { user.age_band },
                format: ->(band) { AGE_BAND_LABELS.fetch(band) })
        ]),

    # The accounts the user linked on other sites (see SocialProfile), with the
    # username at the last link or refresh. Clients match on the id, because the
    # username can change on the site without Weave knowing.
    new(:social,
        title: "Social profiles", icon: :link,
        description: "See the accounts you linked on other sites, for example GitHub",
        fields: [
          field("Accounts",
                social_profiles: lambda { |user, _application|
                  user.social_profiles.order(:provider).map { |profile| { provider: profile.provider, id: profile.uid, username: profile.username } }
                },
                format: lambda { |profiles|
                  profiles.map { |profile| "#{SocialProfile::PROVIDERS.dig(profile[:provider], :name)}: #{profile[:username]} (ID #{profile[:id]})" }
                })
        ]),

    # The user's roles for each patch, for example
    # {"ganymede": ["lead", "quilt:viewer"]} (see PatchRoles). Quilt depends on
    # this shape: keep it.
    # Only an app whose scopes field lists `patches` gets it. Doorkeeper lets an
    # app with an empty scopes field ask for any user scope, and the patch roster
    # must not reach such an app.
    new(:patches,
        title: "Patch roles", icon: :blocks,
        description: "See your roles for each patch",
        directory: %i[patches],
        fields: [
          field("Patches",
                patches: ->(user, application) { application&.scopes&.exists?("patches") ? PatchRoles.for(user) : {} },
                format: ->(patches) { patches.map { |slug, roles| "#{slug}: #{roles.join(', ')}" } })
        ]),

    # Call the directory API (Api::V1::Directory).
    new(:directory, app: true, title: "Directory API", description: "Look up users of this app (the app's other scopes decide which fields it gets)",
                    directory: %i[sub active]),
    # With `directory`: two facts that only the directory sends. They are not
    # claims, so they are app scopes. The API reads them from the app's scopes.
    new(:guardian, app: true, title: "Guardian check", directory: %i[guardian_verified],
                   description: "With directory: see if Weave checked a minor's guardian"),
    new(:demographics, app: true, title: "Demographics form", directory: %i[demographics_answered],
                       description: "With directory: see if a user answered the demographics form (never the answers)"),
    # With `directory`: the Slack ID of one user who may not use the app
    # (Api::V1::Directory::UsersController). The API reads it from the app's
    # scopes, not the token's.
    # Users that the app may serve come with their Slack ID too.
    new(:slack_lookup, app: true, superadmin: true, title: "Slack ID lookup", directory: %i[slack_id],
                       description: "Look up the Slack ID of anyone in Weave"),
    # Read a member's shipping address to print a label
    # (Api::V1::Directory::ShippingAddressesController).
    new(:fulfillment, app: true, title: "Shipping address API", description: "Read the shipping address of a user of this app"),
    # Quilt and Stash check these tokens at introspection.
    new(:quilt, app: true, title: "Quilt", description: "Call the Quilt patch API"),
    new(:stash, app: true, title: "Stash", description: "Archive URLs in Stash"),
    # Introspect the `client_credentials` tokens of other apps (see
    # `allow_token_introspection` in doorkeeper.rb).
    new(:introspect, app: true, superadmin: true, title: "Introspection", description: "Check the app tokens of other apps")
  ].freeze

  BY_NAME = ALL.index_by(&:name).freeze

  class << self
    def fetch(name) = BY_NAME.fetch(name.to_sym)

    def user_scopes = ALL.reject(&:app?)

    def app_scopes = ALL.select(&:app?)

    def superadmin_scopes = ALL.select(&:superadmin?)

    # The scope and every composite scope that includes it. Use it where a
    # check for one scope must also accept those.
    def names_granting(name)
      user_scopes.select { |scope| scope.name == name || scope.includes.include?(name) }.map(&:name)
    end

    # The directory API fields that an app with these scopes gets.
    def directory_fields(names)
      BY_NAME.values_at(*names.map(&:to_sym)).compact.flat_map(&:directory_fields).uniq
    end

    # Yields each claim, the scopes that give it, and the lambda for its value.
    # `sub` is left out: the gem adds it.
    def each_claim
      user_scopes.flat_map(&:fields).uniq(&:key).each do |field|
        scopes = user_scopes.select { |scope| scope.fields.include?(field) }.map(&:name)
        field.claims.except(:sub).each { |claim, value| yield claim, scopes, value }
      end
    end

    # What the consent page shows for the requested scopes: a Consent for each
    # scope, with [label, value] pairs. A value shows one time. A scope with
    # nothing left to show is dropped.
    def consent(names, user, application)
      requested = names.map(&:to_sym)
      seen = []
      user_scopes.select { |scope| requested.include?(scope.name) }.filter_map do |scope|
        fields = scope.fields.reject { |field| seen.include?(field.key) }
        next if fields.empty?

        seen.concat(fields.map(&:key))
        Consent.new(scope:, values: fields.map { |field| [field.label, field.value(user, application)] })
      end
    end

  end

end
