# frozen_string_literal: true

# == Schema Information
#
# Table name: users
# Database name: primary
#
#  id                        :bigint           not null, primary key
#  acknowledged_over_13_at   :datetime
#  birthday_ciphertext       :text
#  code_of_conduct_exempt    :boolean          default(FALSE), not null
#  confirmation_sent_at      :datetime
#  confirmation_token        :string
#  developer_mode            :boolean          default(FALSE), not null
#  directory_linked_at       :datetime
#  directory_object_guid     :string
#  email_bidx                :string           not null
#  email_ciphertext          :text             not null
#  email_confirmed_at        :datetime
#  first_name                :string           not null
#  last_name                 :string           not null
#  legal_first_name          :string
#  legal_last_name           :string
#  locked_at                 :datetime
#  onboarding_step           :string
#  password_digest           :string           not null
#  phone_number_ciphertext   :text
#  pronouns                  :string
#  referral_source           :string
#  referral_source_detail    :string
#  role                      :integer          default("user"), not null
#  seen_keyboard_hints       :string           default([]), not null, is an Array
#  session_duration_seconds  :integer          default(2592000), not null
#  signup_scenario           :string
#  slack_birthday_ciphertext :text
#  slack_city                :string
#  slack_coc_accepted_at     :datetime
#  slack_coc_messages        :jsonb            not null
#  slack_coc_requested_at    :datetime
#  slack_cost_center         :string
#  slack_country             :string
#  slack_department          :string
#  slack_display_name        :string
#  slack_division            :string
#  slack_github              :string
#  slack_invited_at          :datetime
#  slack_joined_at           :datetime
#  slack_linkedin            :string
#  slack_membership          :string           default("pending"), not null
#  slack_organization        :string
#  slack_phone_ciphertext    :text
#  slack_profile_image_url   :string
#  slack_profile_synced_at   :datetime
#  slack_pronouns            :string
#  slack_role_description    :text
#  slack_start_date          :date
#  slack_state               :string
#  slack_status_emoji        :string
#  slack_status_text         :string
#  slack_title               :string
#  slack_website             :string
#  status                    :enum             default("active"), not null
#  created_at                :datetime         not null
#  updated_at                :datetime         not null
#  manager_id                :bigint
#  p_id                      :string           not null
#  slack_id                  :string
#  slack_manager_id          :string
#  webauthn_id               :string
#
# Indexes
#
#  index_users_on_confirmation_token  (confirmation_token) UNIQUE
#  index_users_on_email_bidx          (email_bidx) UNIQUE
#  index_users_on_manager_id          (manager_id)
#  index_users_on_p_id                (p_id) UNIQUE
#  index_users_on_webauthn_id         (webauthn_id) UNIQUE
#
# Foreign Keys
#
#  fk_rails_...  (manager_id => users.id)
#
require "securerandom"

class User < ApplicationRecord
  include AASM
  include UnchangedCiphertext

  include EncodedIds::HashidIdentifiable
  set_public_id_prefix :usr

  # set flipper id to p_id
  def flipper_id
    p_id
  end

  # Generate a random password guaranteed to satisfy #password_complexity
  # (at least one uppercase, lowercase, digit, and special character, length >= 8).
  # Used for accounts that only ever authenticate via magic links (e.g. signups
  # and users provisioned from Slack).
  def self.generate_secure_password
    specials = "!@#$%^&*()_+-=[]{}|;:,.<>?".chars
    required = [
      ("A".."Z").to_a.sample,
      ("a".."z").to_a.sample,
      SecureRandom.random_number(10).to_s,
      specials.sample
    ]
    filler = SecureRandom.alphanumeric(20).chars
    (required + filler).shuffle.join
  end

  # Personal data, encrypted with Lockbox. email has a blind index, so
  # find_by(email:), where(email:) and the uniqueness check work, but only for
  # the whole address: SQL can't match a part of it, sort by it or compare
  # birthdays.
  ENCRYPTED_FIELDS = %i[email phone_number slack_phone].freeze
  ENCRYPTED_DATES = %i[birthday slack_birthday].freeze
  has_encrypted(*ENCRYPTED_FIELDS)
  has_encrypted(*ENCRYPTED_DATES, type: :date)
  blind_index :email
  skip_unchanged_ciphertext(*ENCRYPTED_FIELDS, *ENCRYPTED_DATES)

  # The versions keep the ciphertext columns, never the values.
  has_paper_trail skip: ENCRYPTED_FIELDS + ENCRYPTED_DATES
  has_secure_password

  # What admins did to this account, with the reason (see AdminActivity), and
  # what this user did as an admin. The events are audit records: they stay
  # when the account is deleted, without the link to the person.
  include PublicActivity::Common
  has_many :activities, class_name: "PublicActivity::Activity", as: :trackable, dependent: :nullify
  has_many :owned_activities, class_name: "PublicActivity::Activity", as: :owner, dependent: :nullify

  has_many :visits, class_name: "Ahoy::Visit", dependent: :destroy

  # The visit this person signed up in. nil for an account that an admin made.
  # Later visits are no use here: the links in our emails carry UTM values too.
  # An account merge can bring in older visits, so it looks back one day only.
  def signup_visit = visits.where(started_at: (created_at - 1.day)..created_at).order(:started_at).last

  has_many :user_sessions, class_name: "User::Session", dependent: :destroy
  has_many :magic_links, class_name: "User::MagicLink", dependent: :destroy
  has_many :passkeys, class_name: "User::Passkey", dependent: :destroy
  # Two-factor sign-in (see TwoFactor).
  has_one :totp, class_name: "User::Totp", dependent: :destroy
  has_many :backup_codes, class_name: "User::BackupCode", dependent: :delete_all
  has_many :login_attempts, dependent: :delete_all
  has_many :social_profiles, dependent: :destroy

  # First, because it reads rows that the associations below delete.
  before_destroy -> { AppSessionCheck.account_deleted(self) }

  # All email addresses belonging to this user. users.email stays the canonical
  # primary address and is mirrored into this table (is_primary flag).
  # delete_all so hard-deleting a user isn't blocked by the primary-address
  # destroy guard on EmailAddress.
  has_many :email_addresses, dependent: :delete_all
  has_many :email_change_requests, dependent: :delete_all

  # Address associations
  has_many :addresses, as: :addressable, dependent: :destroy, class_name: "UserAddress", inverse_of: :addressable
  has_one :shipping_address, -> { where(address_type: "Shipping") }, as: :addressable, class_name: "UserAddress", dependent: :destroy, inverse_of: :addressable
  has_one :billing_address, -> { where(address_type: "Billing") }, as: :addressable, class_name: "UserAddress", dependent: :destroy, inverse_of: :addressable

  # Manager/Reports relationships (only for staff/contractors)
  belongs_to :manager, class_name: "User", optional: true
  has_many :reports, class_name: "User", foreign_key: "manager_id", dependent: :nullify

  # The apps the user signed in to. The database deletes these with the account.
  has_many :app_sign_ins, dependent: nil, inverse_of: :user

  # OAuth tokens/grants issued to this user as the resource owner.
  # Destroyed with the user so hard-deletes don't raise foreign key violations.
  has_many :oauth_access_grants, class_name: "Doorkeeper::AccessGrant",
                                 foreign_key: :resource_owner_id, dependent: :destroy, inverse_of: false
  has_many :oauth_access_tokens, class_name: "Doorkeeper::AccessToken",
                                 foreign_key: :resource_owner_id, dependent: :destroy, inverse_of: false

  # Groups gate access to OAuth apps. Only unexpired memberships count.
  has_many :group_memberships, class_name: "Group::Membership", dependent: :destroy
  has_many :active_group_memberships, -> { active }, class_name: "Group::Membership", inverse_of: :user, dependent: nil
  # The groups the user was added to. The onboarding waivers and patch roles
  # read these: they never pass through a nested group.
  has_many :groups, through: :active_group_memberships, dependent: :destroy
  # The same groups and every group they are inside. App access reads these
  # (see EffectiveGroupMembership).
  has_many :effective_group_memberships, -> { for_readers }, inverse_of: :user, dependent: nil
  has_many :effective_groups, through: :effective_group_memberships, source: :group
  has_many :added_group_memberships, class_name: "Group::Membership",
                                     foreign_key: :added_by_id, dependent: :nullify, inverse_of: :added_by
  has_many :created_groups, class_name: "Group",
                            foreign_key: :created_by_id, dependent: :nullify, inverse_of: :created_by
  # Permissions on groups that name this user (see GroupPermissions).
  has_many :group_grants, as: :grantee, dependent: :destroy
  # Apps this user is responsible for (see AppOwner).
  has_many :app_owners, dependent: :destroy
  has_many :owned_apps, through: :app_owners, source: :application

  # Requests for access to restricted apps (see AccessRequest). The database
  # empties decided_by_id when the person who decided is deleted.
  has_many :access_requests, dependent: :destroy

  # OAuth apps this member made, and the apps of others they help to manage
  # (see DeveloperApps). On delete, their apps go to a collaborator or are
  # deleted.
  has_many :developer_apps, class_name: "Doorkeeper::Application", foreign_key: :owner_id, dependent: nil, inverse_of: :owner
  has_many :developer_app_collaborations, class_name: "DeveloperAppCollaborator", dependent: :destroy, inverse_of: :user
  before_destroy -> { DeveloperApps.release!(self) }, prepend: true

  # Parent or guardian consent requests for a member under 18 (see
  # GuardianConsent). They stay after the account is deleted: the database
  # empties user_id, and PurgeGuardianConsentsJob removes them later.
  has_many :guardian_consents, dependent: nil, inverse_of: :user
  before_destroy :mark_guardian_consents_account_deleted

  # Identity verification attempts (see Verification). They stay after the
  # account is deleted: they are audit records, and the database empties
  # user_id.
  has_many :verifications, dependent: nil, inverse_of: :user
  # US residency checks (see ResidencyCheck). Like verifications, they stay as
  # audit records when the account is deleted.
  has_many :residency_checks, dependent: nil, inverse_of: :user
  # A birthday or legal name change ends a standing pass: the member needs a
  # new call (see VerificationFlow.require_reverification). This also catches
  # a change an admin makes.
  after_update :require_reverification_for_identity_change, if: :identity_attributes_changed?
  # Any delete path starts the retention window of the audit records (see
  # DataRetention::Sweeps). The deletion pipeline sets it first.
  before_destroy :mark_verifications_account_deleted

  # Data handling, takeout and deletion (see DataCategories and
  # DeletionPipeline). The pipeline folds or detaches participation rows
  # before the user row goes. Financial records stay under their obligation:
  # the database empties user_id.
  has_many :program_participations, dependent: :delete_all
  has_many :grant_disbursements, dependent: nil
  has_many :deletion_requests, dependent: nil
  has_many :takeout_requests, dependent: :destroy
  has_many :dormancy_warnings, dependent: :delete_all
  has_many :funder_consents, dependent: :delete_all
  has_many :saml_sign_ins, dependent: :delete_all
  # When staff saw this member's sensitive details, and why.
  has_many :sensitive_data_accesses, dependent: :delete_all

  # The Knot: the one-way hash set of this member's IDs (see Knot). It stays
  # after the account is deleted. The deletion pipeline calls
  # KnotLinker.write_record_and_detach!, and the database empties user_id.
  has_one :knot, dependent: nil, inverse_of: :user

  # Staff and identity roles are rows in user_roles (see Role, UserRole,
  # RoleGrants and config/roles.yml). The admin tier stays in `role` above.
  #
  # The identity team runs verification. Key holders approve break-glass
  # access to stored ID images, and the lead gets every break-glass notice
  # (see BreakGlass). Changes go through IdentityGovernance: two people add a
  # verifier or change the lead, the whole board changes a key holder, and one
  # owner or lead removes a member at once.
  has_many :user_roles, dependent: nil, inverse_of: :user
  has_many :active_user_roles, -> { active.includes(:role) }, class_name: "UserRole", inverse_of: false, dependent: nil

  # The old boolean column of each role. The columns stay in the table until
  # a later migration drops them (docs/KYC_ROLLOUT.md), but Weave neither
  # reads nor writes them: the accessors below read the roles. They are
  # ignored, so a stray user.is_board reads the role and never the stale
  # column. Do not query them with where(is_board: true): use the scopes.
  LEGACY_ROLE_COLUMNS = {
    "identity_team"       => "verifier",
    "identity_lead"       => "identity_lead",
    "identity_key_holder" => "key_holder",
    "is_board"            => "board",
    "is_staff"            => "staff",
    "is_contractor"       => "contractor"
  }.freeze
  self.ignored_columns += LEGACY_ROLE_COLUMNS.keys

  # Preload the roles of a list of users (no N+1 for user.is_board and the
  # other accessors).
  scope :with_roles, -> { includes(:active_user_roles) }
  # Users with an active assignment of the role. scope: nil is a global
  # assignment, :any is any scope.
  scope :with_role, lambda { |key, scope: nil|
    assignments = UserRole.active.for_role(key)
    assignments = assignments.where(scope:) unless scope == :any
    where(id: assignments.select(:user_id))
  }
  scope :identity_team, -> { with_role("verifier") }
  scope :identity_key_holders, -> { identity_team.with_role("key_holder") }
  scope :identity_leads, -> { identity_team.with_role("identity_lead") }
  scope :board_members, -> { with_role("board") }
  scope :staff_members, -> { with_role("staff") }
  scope :contractors, -> { with_role("contractor") }
  validate :identity_roles_need_identity_team, if: :pending_role_changes?
  validate :identity_key_holder_limit, if: -> { pending_role_changes? && pending_role_grant?("key_holder") }
  after_save :apply_pending_role_changes, if: :pending_role_changes?
  # Account deletion revokes every role first, so the rows stay as history
  # (the database refuses to delete them).
  before_destroy :revoke_roles_for_deletion
  # The hardware keys (YubiKeys) of a key holder (see KeyCustody). Staff
  # records: the database deletes them with the account.
  has_many :identity_hardware_keys, dependent: nil
  # Self-reported demographics are sealed in DemographicsVault, with no
  # association here: the app has no read path to them. On delete, the sealed
  # answers fold into the departed totals before the user row goes. The
  # deletion pipeline folds first with its own cohorts, which makes this a
  # no-op.
  before_destroy :fold_demographics

  # OAuth apps this user may use by a direct grant (see AppAccess).
  has_many :application_access_grants, as: :grantee, dependent: :destroy
  # OAuth app roles given to this user directly (see ApplicationRole).
  has_many :application_role_assignments, as: :assignee, dependent: :destroy
  has_many :patch_role_assignments, as: :assignee, dependent: :destroy

  # Accounts merged into this one (see AccountMerges). The rows go with the
  # account (the database cascades), after user.deleted named the old IDs.
  has_many :account_merges, -> { completed }, foreign_key: :survivor_id, dependent: nil, inverse_of: :survivor
  before_destroy :forget_account_merges
  # Set by AccountMerges when it deletes a merged account: the webhook is then
  # user.merged, not user.deleted.
  attr_accessor :merged_into

  # Records this user created. Nullify on delete so the records survive.
  has_many :created_services, class_name: "Service",
                              foreign_key: :created_by_id, dependent: :nullify, inverse_of: :created_by
  has_many :created_service_keys, class_name: "Service::Key",
                                  foreign_key: :created_by_id, dependent: :nullify, inverse_of: :created_by
  has_many :created_service_webhooks, class_name: "Service::Webhook",
                                      foreign_key: :created_by_id, dependent: :nullify, inverse_of: :created_by

  accepts_nested_attributes_for :shipping_address, :billing_address, allow_destroy: true

  before_save :set_address_types
  after_create :send_confirmation_email
  after_create :create_primary_email_address
  after_update :sync_primary_email_address, if: -> { saved_change_to_email? || saved_change_to_email_confirmed_at? }
  after_update :revoke_oauth_access!, if: :lost_ability_to_authenticate?
  after_update_commit :push_pronouns_to_slack, if: :pronouns_need_push?
  before_save :note_system_group_attribute_changes
  after_commit :sync_system_groups, on: [:create, :update], if: -> { @system_group_attributes_changed }

  # Webhook events for services (docs/WEBHOOKS.md).
  after_create -> { WebhookDispatcher.emit("user.created", WebhookPayloads.user(self)) }
  after_update :emit_user_updated, if: -> { WebhookPayloads.changed_user_fields(saved_changes).any? }
  after_destroy :emit_user_deleted

  # Pronouns are one field, kept in sync with the Slack profile:
  # - An edit in Weave is pushed to Slack (blank clears Slack too) by
  #   PushPronounsToSlackJob, which retries until Slack accepts it.
  # - When an account is first linked to Slack, Weave's value wins and is
  #   pushed. If Weave has none, Slack's value is taken.
  # - A value set in Slack comes back through the Slack webhooks and the Slack
  #   sync (see #apply_slack_pronouns!). A blank Slack field never clears
  #   Weave, so clearing is done in Weave.
  # slack_pronouns holds the last value known to be in Slack. A pull only
  # changes Weave when Slack differs from it, so an edit that has not reached
  # Slack yet is not reverted by the old Slack value.
  PRONOUNS_MAX_LENGTH = 50

  # Shown when an email is on a blocked domain (see Weave.signup_blocked?).
  # It does not say why, so it does not reveal the blocklist.
  SIGNUP_BLOCKED_MESSAGE = "can't be used with Weave"
  UNDELIVERABLE_MESSAGE = "can't receive email. Check it for typos."

  # "How did you hear about Patchwork?" on the signup form. Optional. The
  # detail is free text, for example who referred them or which event.
  REFERRAL_SOURCES = {
    "friend"       => "A friend or member",
    "school"       => "School or club",
    "event"        => "An event or hackathon",
    "social_media" => "Social media",
    "search"       => "Search engine",
    "other"        => "Other"
  }.freeze
  REFERRAL_SOURCE_DETAIL_MAX_LENGTH = 255
  validates :referral_source, inclusion: { in: REFERRAL_SOURCES.keys }, allow_blank: true
  validates :referral_source_detail, length: { maximum: REFERRAL_SOURCE_DETAIL_MAX_LENGTH }

  # Set by the admin user form, so an admin can still create an account on a
  # blocked domain.
  attr_accessor :skip_signup_blocklist

  enum :role, {
    user: 0,
    admin: 1,
    superadmin: 2,
    owner: 3
  }

  # Full membership of the Patchwork Labs Slack: in the workspace as a regular
  # member, not a guest. Everyone starts `pending` and becomes a `member` once
  # Slack reports them as one (see .slack_membership_for), which for new
  # signups means after they accept the code of conduct. OAuth clients read it
  # as the `slack_member` claim.
  enum :slack_membership, { pending: "pending", member: "member" }, prefix: :slack

  # Full Slack members who have not accepted the code of conduct. They joined
  # before the code-of-conduct flow, so nothing has asked them yet (see
  # CodeOfConductRequestJob). Exempt users are left out.
  # Members of a project group that waives the code of conduct are left out
  # too (see #code_of_conduct_required?).
  scope :code_of_conduct_pending, lambda {
    waived = Group::Membership.active.joins(:group).where(groups: { waives_code_of_conduct: true }).select(:user_id)
    slack_member.where(slack_coc_accepted_at: nil, code_of_conduct_exempt: false).where.not(slack_id: nil).where.not(id: waived)
  }

  # Guests who joined the Slack but never accepted the code of conduct, so they
  # only see #start-here (see NudgeStuckSlackGuestsJob).
  scope :stuck_in_start_here, lambda {
    waived = Group::Membership.active.joins(:group).where(groups: { waives_code_of_conduct: true }).select(:user_id)
    slack_pending.where(slack_coc_accepted_at: nil, code_of_conduct_exempt: false).where.not(slack_id: nil).where.not(id: waived)
  }

  # Names the Slack import saves when a Slack profile has no name.
  PLACEHOLDER_NAMES = %w[NOTSET Unknown User].freeze
  scope :name_missing, -> { where(first_name: PLACEHOLDER_NAMES).or(where(last_name: PLACEHOLDER_NAMES)) }

  # The admin search: a part of the name or the Weave ID (also the
  # old one of a merged account), or the whole email.
  scope :search, lambda { |query|
    query = query.to_s.strip
    where("users.first_name ILIKE :t OR users.last_name ILIKE :t OR users.p_id ILIKE :t " \
          "OR (users.first_name || ' ' || users.last_name) ILIKE :t", t: "%#{sanitize_sql_like(query)}%")
      .or(where(email: query))
      .or(where(id: AccountMerge.survivor_ids_matching("%#{sanitize_sql_like(query)}%")))
  }

  scope :last_seen_within, ->(ago) { joins(:user_sessions).where(user_sessions: { last_seen_at: ago.. }).distinct }
  scope :currently_online, -> { last_seen_within(15.minutes.ago) }
  scope :active, -> { last_seen_within(30.days.ago) }
  def active? = last_seen_at && (last_seen_at >= 30.days.ago)

  scope :user, -> { where(role: %w[user admin superadmin owner]) }
  scope :admin, -> { where(role: %w[admin superadmin owner]) }
  scope :superadmin, -> { where(role: %w[superadmin owner]) }
  scope :owner, -> { where(role: "owner") }

  validates :first_name, presence: true
  validates :last_name, presence: true
  validates :email, presence: true, uniqueness: true
  validates_email_format_of :email
  validates :email, undisposable: { message: "Sorry, but we do not accept disposable email providers." }
  normalizes :email, with: ->(email) { email.strip.downcase }
  validate :email_not_claimed_by_another_user
  validate :email_domain_not_blocked, on: :create, unless: :skip_signup_blocklist
  validate :email_deliverable, on: :create, if: -> { EmailDeliverability.enabled? }
  normalizes :legal_first_name, :legal_last_name, with: ->(name) { name.strip.presence }
  validates :legal_first_name, :legal_last_name, length: { maximum: 100 }
  normalizes :pronouns, with: ->(pronouns) { pronouns.strip.presence }
  validates :pronouns, length: { maximum: PRONOUNS_MAX_LENGTH }
  validates :password, presence: true, length: { minimum: 8 }, if: lambda {
    new_record? || password.present?
  }
  validate :password_complexity, if: lambda {
    new_record? || password.present?
  }
  validate :validate_phone_number, if: -> { phone_number.present? }
  # Sign-up asks for a birthday and turns away people under MINIMUM_AGE.
  # Accounts made another way (the Slack import, an admin) can have none: Weave
  # asks for it at the next sign-in (see #slack_onboarding_step).
  attr_accessor :signing_up

  validates :birthday, presence: { message: "is required" }, if: :signing_up
  validate :birthday_plausible, if: -> { birthday.present? && will_save_change_to_birthday? }
  validate :old_enough_to_sign_up, if: -> { signing_up && birthday.present? }
  before_save :parse_phone_number
  # PWL{digit}{9 uppercase hex characters}, e.g. PWL5A1B2C3D4. Staging uses
  # SPWL instead (see Weave.p_id_prefix), and each deployment only accepts its
  # own prefix.
  #
  # Uppercase only, matching what `generate_p_id` has emitted since the column
  # existed. p_id is the OIDC `sub`: relying parties compare it byte for byte to
  # decide who someone is, so one identity must not have two spellings. The
  # previous /[a-fA-F0-9]/ admitted a lowercase variant that nothing produced
  # and no consumer would have matched.
  validates :p_id, presence: true, uniqueness: true, format: {
    with: ->(_user) { p_id_format },
    message: "PWL ID failed format validation"
  }

  def self.p_id_format = /\A#{Weave.p_id_prefix}\d[A-F0-9]{9}\z/

  before_validation :generate_p_id, on: :create

  # State machine for user status
  # whiny_persistence: false keeps the AASM 5 behavior: a bang event that
  # fails validation returns false and does not raise. AASM 6 raises.
  aasm column: :status, whiny_persistence: false do
    state :active, initial: true
    state :suspended
    state :deactivated

    event :suspend do
      transitions from: :active, to: :suspended
    end

    event :reactivate do
      transitions from: %i[suspended deactivated], to: :active
    end

    event :deactivate do
      transitions from: %i[active suspended], to: :deactivated
    end
  end

  # True when the name is one the Slack import made up (see PLACEHOLDER_NAMES).
  def name_missing? = PLACEHOLDER_NAMES.include?(first_name) || PLACEHOLDER_NAMES.include?(last_name)

  def full_name
    # Display names capitalized (many Slack-imported names arrive lowercase).
    # Only upcase the first letter of each word so intentional casing like
    # "McDonald" or "O'Brien" is preserved.
    "#{first_name} #{last_name}".strip.gsub(/\b\p{L}/, &:upcase)
  end

  def name
    full_name
  end

  # Legal name is stored separately from the preferred name (first_name /
  # last_name) and only used where a legal name is required (e.g. contracts,
  # payroll). Falls back to the preferred name when unset.
  def legal_name?
    legal_first_name.present? || legal_last_name.present?
  end

  def legal_full_name
    return full_name unless legal_name?

    "#{legal_first_name.presence || first_name} #{legal_last_name.presence || last_name}"
  end

  # Where the member says they live: the profile location, else the state and
  # country of the shipping address. nil when the account has neither. The
  # verifier checks it against the ID on the call (region_consistent).
  def self_reported_region
    profile = [slack_city, slack_state, slack_country].compact_blank.join(", ")
    return profile if profile.present?

    [shipping_address&.state, shipping_address&.country].compact_blank.join(", ").presence
  end

  def initials
    "#{first_name&.[](0)}#{last_name&.[](0)}".upcase
  end

  # Whether this account may sign in at all: unlocked and in the active status.
  # (User#active? is overloaded for "recently seen", so compare the status
  # column directly.)
  def can_authenticate?
    !locked? && status.to_s == "active"
  end

  # Roles that act on other people's data or money, below the admin tier.
  TWO_FACTOR_ROLES = %w[verifier identity_lead key_holder board patch_lead].freeze

  def two_factor_on? = User::Totp.verified.exists?(user_id: id)

  # Whether this account must have two-factor sign-in: every admin, and every
  # holder of a role above. Optional for everyone else (docs/TWO_FACTOR.md).
  def two_factor_required? = admin? || role_keys.intersect?(TWO_FACTOR_ROLES)

  # Whether an email link or a password needs a second factor to sign in (see
  # LoginAttempt and SessionAuthenticator). When two-factor is required, a
  # passkey is enough to ask for it. A compromised one counts too, so that a
  # copied key does not turn the second step off.
  def needs_second_factor? = two_factor_on? || (two_factor_required? && passkeys.exists?)

  # The WebAuthn user handle that this user's passkeys carry. It is random so
  # that a passkey does not hold the email or the database id, and it is made
  # the first time the user adds a passkey.
  def ensure_webauthn_id!
    update_column(:webauthn_id, WebAuthn.generate_user_id) if webauthn_id.blank? # rubocop:disable Rails/SkipsModelValidations
    webauthn_id
  end

  def last_seen_at
    user_sessions.maximum(:last_seen_at)
  end

  # The member's time zone for email and Slack: the browser time zone of
  # their newest own sign-in (not an impersonation) with a zone Weave knows.
  # UTC when there is none. A session the member revoked does not count, nor
  # does except: a sign-in that may not be theirs.
  def time_zone(except: nil)
    names = user_sessions.not_impersonated.where(revoked_at: nil).where.not(id: except).where.not(timezone: [nil, ""]).order(created_at: :desc).limit(20).pluck(:timezone)
    names.lazy.filter_map { |name| TimeHelper.find_zone(name) }.first || ActiveSupport::TimeZone["UTC"]
  end

  def last_login_at
    user_sessions.maximum(:created_at)
  end

  # When the member last used Weave: the newest sign-in or session activity,
  # or the sign-up. The dormancy clock starts here (see DormancyJob).
  def last_active_at
    [user_sessions.maximum(:last_seen_at), user_sessions.maximum(:created_at), created_at].compact.max
  end

  def locked?
    locked_at.present?
  end

  def lock!
    transaction do
      update!(locked_at: Time.zone.now)

      # End every session, and keep the rows: with none, the first sign-in after
      # an unlock would look like the sign-up and send no new-device email. The
      # ended ones are revoked too, so no device from before the lock is known.
      user_sessions.where(revoked_at: nil).find_each(&:revoke!)
    end
  end

  def unlock!
    update!(locked_at: nil)
  end

  # Revoke every OAuth access token (and with it, its refresh token) and every
  # unredeemed authorization code issued to this user, across all clients.
  #
  # Runs automatically whenever an update leaves the account unable to sign in
  # (locked, suspended, deactivated): ending the Weave sessions alone leaves
  # other apps working off access tokens for up to two hours and, worse, off
  # refresh tokens that never expire, so a locked account could keep minting
  # new access indefinitely.
  def revoke_oauth_access!
    now = Time.current
    oauth_access_tokens.where(revoked_at: nil).update_all(revoked_at: now) # rubocop:disable Rails/SkipsModelValidations
    oauth_access_grants.where(revoked_at: nil).update_all(revoked_at: now) # rubocop:disable Rails/SkipsModelValidations
    # The apps' own sessions (see AppSessionCheck).
    RevokeLostAppAccessJob.perform_later(user_id: id)
  end

  # Issues a fresh link and mails it. Existing unused links stay valid — see
  # User::MagicLink for why.
  def send_magic_link(requested_ip: nil, return_to: nil)
    link = User::MagicLink.issue!(self, requested_ip: requested_ip, return_to: return_to)
    MagicLinkJob.perform_later(self, LinkToken.new(link.token))
    true
  rescue ActiveRecord::RecordInvalid => e
    Rails.logger.error "Failed to issue magic link for user #{p_id}: #{e.record.errors.full_messages.join(', ')}"
    false
  end

  # Clicking a link that was only ever delivered to this address demonstrates
  # exactly what the confirmation email asks for, so don't ask for it a second
  # time. Accounts created by import have no confirmation behind them, and
  # without this every one of them has to collect a second email before they
  # can use the account at all.
  def confirm_email_from_magic_link!
    return if email_verified?

    verify_email
  end

  def regen_pid
    old_pid = p_id
    self.p_id = nil
    generate_p_id
    save!
    # The digital ID provider files face templates under the Weave ID. The
    # old one is never erased later, so erase its templates now.
    EraseDigitalIdFacesJob.perform_later(old_pid) if old_pid.present? && verifications.where.not(digital_id_provider: nil).exists?
    Rails.logger.info "Regenerated p_id for user #{id}: #{old_pid} -> #{p_id}"
    p_id
  end

  # Look a user up by any email that can identify them: the primary
  # (users.email) or any confirmed additional address. Unconfirmed additional
  # addresses never resolve — they aren't proven to belong to the user yet.
  def self.find_for_any_email(value)
    normalized = value.to_s.strip.downcase
    return nil if normalized.blank?

    find_by(email: normalized) || EmailAddress.confirmed.find_by(email: normalized)&.user
  end

  # Look a user up by Weave ID: their own, or the old one of an account that
  # was merged into theirs.
  def self.for_weave_id(value)
    return nil if value.blank?

    find_by(p_id: value.to_s) || AccountMerge.completed.find_by(merged_p_id: value.to_s)&.survivor
  end

  def primary_email_address
    email_addresses.find_by(is_primary: true)
  end

  def email_verified?
    email_confirmed_at.present?
  end

  def verify_email
    update!(email_confirmed_at: Time.current, confirmation_token: nil)
  end

  # Only sets the token: no mail goes out yet. Members confirm their address by
  # signing in with a magic link (see #confirm_email_from_magic_link!).
  def send_confirmation_email
    generate_confirmation_token
    self.confirmation_sent_at = Time.current
    save!
    true
  rescue => e
    Rails.logger.error "Failed to send confirmation email for user #{p_id}: #{e.message}"
    false
  end

  # The sign-in link confirms the address (AuthController#confirm_magic_link).
  # The wait starts before the send, in one write that skips validation, so
  # requests at the same time, or a row that is not valid, send one email.
  def resend_confirmation_link(requested_ip: nil, return_to: nil)
    rows = self.class.where(id: id)
    free = rows.where(confirmation_sent_at: nil).or(rows.where(confirmation_sent_at: ..5.minutes.ago))
    return false if free.update_all(confirmation_sent_at: Time.current).zero? # rubocop:disable Rails/SkipsModelValidations

    reload
    return true if send_magic_link(requested_ip: requested_ip, return_to: return_to)

    update_column(:confirmation_sent_at, nil) # rubocop:disable Rails/SkipsModelValidations
    false
  end

  def confirmation_period_valid?
    return false if confirmation_sent_at.nil?

    Time.current - confirmation_sent_at < 5.minutes
  end

  def admin?
    # Override enum method to include owner, superadmin, and admin roles
    %w[admin superadmin owner].include?(role)
  end

  def superadmin?
    # Override enum method to include owner and superadmin roles
    %w[superadmin owner].include?(role)
  end

  def is_manager_or_manageable?
    # Users who are staff or contractors can have/be managers
    is_staff || is_contractor
  end

  # -- Roles (see RoleGrants) --------------------------------------------

  # True when the user holds the role. scope: nil asks for a global
  # assignment. A change set through a compatibility setter (is_board = true)
  # counts before the save.
  def has_role?(key, scope: nil)
    key = key.to_s
    return @pending_role_changes[key] if scope.nil? && @pending_role_changes&.key?(key)

    scope = scope&.to_s
    active_user_roles.any? { |assignment| assignment.role.key == key && assignment.scope == scope }
  end

  # The scopes of a scopable role the user holds (for example the program
  # keys of a patch lead).
  def role_scopes(key)
    key = key.to_s
    active_user_roles.select { |assignment| assignment.role.key == key }.filter_map(&:scope)
  end

  # The keys of every role the user holds.
  def role_keys = active_user_roles.map { |assignment| assignment.role.key }.uniq

  # Drops the cached roles, after a grant or revoke.
  def reload_roles!
    association(:active_user_roles).reset
    association(:user_roles).reset
    self
  end

  def reload(*)
    @pending_role_changes = nil
    super
  end

  # Compatibility accessors: user.is_board, user.identity_team and the rest
  # read the roles. The setters stage a change that applies at the save,
  # through RoleGrants.grant! and .revoke! with no rule check: they are for
  # the console and specs, like a column write was. The app grants roles
  # through RoleGrants.grant, .revoke and IdentityGovernance.
  LEGACY_ROLE_COLUMNS.each do |column, key|
    define_method(column) { has_role?(key) }
    define_method(:"#{column}?") { has_role?(key) }
    define_method(:"#{column}=") do |value|
      (@pending_role_changes ||= {})[key] = ActiveModel::Type::Boolean.new.cast(value) || false
    end
  end

  # Membership attributes. `role` governs access (user/admin/superadmin/owner);
  # staff and board are orthogonal roles that configure capabilities, not
  # access tiers. A plain member with no elevated role is a "community member".
  def board? = is_board
  def staff? = is_staff
  def contractor? = is_contractor
  def community_member? = user?

  # In the Slack workspace already — a slack_id is only ever set by syncing
  # against a real workspace member (invite acceptance, team-join webhook, or
  # profile sync), so its presence means they joined, whether or not Weave
  # sent the invite. They can still be a guest: see #slack_member?.
  def in_slack_workspace? = slack_id.present?

  # Members under 18 need a parent or guardian's consent (see
  # GuardianConsent). Age comes from birthday, which a member sets once. No
  # birthday means no known age: Weave asks for it before anything else.
  # Patchwork Labs is for people 13 and older.
  ADULT_AGE = 18
  MINIMUM_AGE = 13

  def under_minimum_age? = birthday.present? && birthday.after?(MINIMUM_AGE.years.ago.to_date)

  def minor? = birthday.present? && birthday.after?(ADULT_AGE.years.ago.to_date)

  # The age group an app with the age scope gets instead of the birthday:
  # under_13, 13_17 or 18_plus, or nil without a birthday. Derived each time,
  # never stored, so it changes on the day the member turns 13 or 18.
  def age_band
    return if birthday.blank?
    return "under_13" if under_minimum_age?

    minor? ? "13_17" : "18_plus"
  end

  def guardian_consent_granted? = guardian_consents.granted.exists?

  def guardian_consent_missing? = minor? && !guardian_consent_granted?

  # A minor whose guardian was checked beyond the email link: an admin
  # recorded a signed form and a call (see GuardianConsent#verified?), or the
  # member passed identity verification with the guardian on the call, which
  # a minor can't pass without a granted consent (see VerificationFlow). Either
  # way it belongs to a consent that is still granted, so a revoke or a new
  # guardian ends it.
  def guardian_verified?
    return false unless minor?

    guardian_consents.granted.where.not(verified_at: nil).exists? || guardian_attended_standing_pass?
  end

  # The pass that stands had the guardian on the call, on a consent still granted.
  def guardian_attended_standing_pass?
    pass = latest_verification
    return false unless pass&.standing_pass? && pass.guardian_attended

    pass.guardian_consent&.granted? || false
  end

  # The guardian passed the provider's ID check, on a consent still granted
  # (see GuardianIdCheck). With it, a member under 18 needs no call.
  # A consent that waits for an admin review (GuardianConsentSignals flagged
  # it, for example the member's own device) does not count until reviewed.
  def guardian_id_checked? = guardian_consents.granted.where.not(id_checked_at: nil).where.not(id: GuardianConsent.needs_review.select(:id)).exists?

  # The request that stands: pending or granted.
  def current_guardian_consent = guardian_consents.live.order(created_at: :desc).first

  # Identity verification (see Verification). Derived from the attempts each
  # time, never stored:
  # - needs_submission: no attempt, or the last attempt needs a new document
  #   or failed (the member submits again after the cooldown).
  # - pending: an attempt is in progress, or a failed attempt waits for the
  #   identity team lead.
  # - needs_submission also when a trigger ended the last pass (a birthday
  #   change, a legal name change or a blacklist review). A pass has no time
  #   limit.
  # - verified: the last attempt passed, and no trigger ended the pass.
  # - ineligible: the identity team lead closed the last attempt.
  VERIFICATION_STATUSES = %w[needs_submission pending verified ineligible].freeze

  def latest_verification = verifications.order(:created_at, :id).last

  def verification_status
    latest = latest_verification
    return "needs_submission" if latest.nil?
    return "verified" if latest.standing_pass?
    return "ineligible" if latest.ineligible?
    return "pending" if latest.in_progress? || latest.escalation_open?

    "needs_submission"
  end

  def identity_verified? = verification_status == "verified"

  # US residency (see ResidencyFlow): us_resident, not_us_resident, pending
  # or needs_check. Residency, never citizenship.
  def us_residency_status = ResidencyFlow.status(self)

  # true or false while a residency result stands, nil otherwise.
  def us_resident? = ResidencyFlow.us_resident?(self)

  # The date of the residency result that stands, or nil.
  def us_residency_checked_on = ResidencyFlow.current_check(self)&.decided_at&.to_date

  # Full years of age today, or nil without a birthday.
  def age_in_years(on: Date.current)
    return nil if birthday.nil?

    years = on.year - birthday.year
    years -= 1 if on < birthday.next_year(years)
    years
  end

  # The blacklist flag of the member's Knot (see Knot). Program grants check
  # it (see KnotGrants).
  def knot_blacklisted? = knot&.blacklisted || false

  # Where this person is in joining the Slack. Drives the /slack onboarding
  # page. Each step is the next thing the person must do.
  #
  # Full members who joined before the code-of-conduct flow still have to
  # accept it. They are not demoted for that, so they skip :awaiting_promotion.
  # Everyone starts with a birthday: Weave sends no Slack invite before it (see
  # InviteToSlackJob). A member under 18 needs no guardian consent for the
  # Slack, only for the apps that require it (see AppAccess).
  def slack_onboarding_step
    return :add_birthday if birthday.nil?
    return :under_minimum_age if under_minimum_age?
    return slack_coc_accepted_at.present? ? :member : :accept_code_of_conduct if slack_member?
    return :awaiting_promotion if in_slack_workspace? && slack_coc_accepted_at.present?
    return :accept_code_of_conduct if in_slack_workspace?
    return :accept_invite if slack_invited_at.present?

    :request_invite
  end

  def slack_onboarding_complete? = slack_onboarding_step == :member

  # Per-project onboarding (see Group#waives_code_of_conduct). People in a
  # sponsored project, such as HackBoston, are in a project group that can
  # waive the Patchwork code of conduct and the Patchwork Slack. Everyone else
  # gets both. An admin can also exempt one person from the code of conduct.
  def code_of_conduct_required?
    return false if code_of_conduct_exempt

    !groups.exists?(waives_code_of_conduct: true)
  end

  def slack_required? = onboarding_scenario.provision_slack? && !groups.exists?(waives_slack: true)

  # How this person joins: the signup page they came through, or the default.
  def onboarding_scenario = OnboardingScenarios.for(self)

  # True while the profile and the home page should send the person to the
  # onboarding page. The birthday applies to everyone. The Slack steps apply
  # only when the person's signup page and project require Slack.
  def onboarding_pending?
    return true if birthday.nil? || under_minimum_age?

    slack_required? && !slack_onboarding_complete?
  end

  # Remembers a code-of-conduct DM that has a live button, so it can be
  # replaced once the user accepts (see SlackCodeOfConductAcceptedJob). Appends
  # in SQL, so two DMs sent at the same time are both kept.
  def remember_code_of_conduct_message!(channel:, ts:)
    return if channel.blank? || ts.blank?

    self.class.where(id: id).update_all( # rubocop:disable Rails/SkipsModelValidations
      ["slack_coc_messages = slack_coc_messages || ?::jsonb", [{ channel: channel, ts: ts }].to_json]
    )
  end

  # Returns the remembered DMs and forgets them. The row lock keeps a DM that
  # is remembered at the same moment from being lost. (with_lock is not used:
  # User#lock! means "lock the account".)
  def take_code_of_conduct_messages!
    messages = self.class.transaction do
      rows = self.class.where(id: id)
      taken = rows.lock.pick(:slack_coc_messages) || []
      rows.update_all(slack_coc_messages: []) # rubocop:disable Rails/SkipsModelValidations
      taken
    end
    messages.map { |message| message.symbolize_keys.slice(:channel, :ts) }
  end

  # The membership a Slack user object (from users.info, users.lookupByEmail,
  # users.list or a team_join/user_change event) entitles its owner to. Guests
  # and deactivated accounts are not members.
  def self.slack_membership_for(slack_user)
    full = !slack_user["deleted"] && !slack_user["is_restricted"] && !slack_user["is_ultra_restricted"]
    full ? "member" : "pending"
  end

  # Records the membership Slack reports for this person. Skips the write when
  # nothing changed, and bumps updated_at so the OIDC updated_at claim moves.
  def apply_slack_membership!(slack_user)
    # A lookup by email can find a different Slack account from the one
    # linked here (e.g. an old account under a former address). Only the
    # linked account decides membership.
    return if slack_id.present? && slack_user["id"].present? && slack_user["id"] != slack_id

    membership = self.class.slack_membership_for(slack_user)
    return if slack_membership == membership

    update_columns(slack_membership: membership, updated_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  # Human-facing membership label for profile/admin display.
  def membership_label
    labels = []
    labels << "Board member" if is_board
    labels << "Staff" if is_staff
    labels << "Contractor" if is_contractor
    labels << "Community member" if labels.empty?
    labels.join(" · ")
  end

  # Make Rails URL helpers use p_id instead of id
  def to_param
    p_id
  end

  def username
    # first three letters of first name plus entire last name, all lowercase
    "#{first_name[0, 3]}#{last_name}".downcase
  end

  # Normalizes a pronouns value read from Slack. Blank and over-long values
  # come back as nil, so they are never stored.
  def self.pronouns_from_slack(value)
    value = value.to_s.strip.presence
    value if value && value.length <= PRONOUNS_MAX_LENGTH
  end

  # Records the pronouns Slack reports for this person. A blank value is
  # ignored, so a Slack profile with no pronouns never clears Weave's. A value
  # that matches the last one seen in Slack is ignored too, so a Weave edit
  # still waiting to be pushed is kept.
  #
  # Pass just_linked: true when the caller has just linked the account to
  # Slack. Weave's value then wins (the push sends it), and Slack's is only
  # taken when Weave has none.
  #
  # Writes with update_columns: the value is already in Slack, so it must not
  # be pushed back, and an unrelated invalid attribute must not block it.
  def apply_slack_pronouns!(value, just_linked: false)
    value = self.class.pronouns_from_slack(value)
    return if value.nil? || value == slack_pronouns

    changes = { slack_pronouns: value }
    unless value == pronouns || (just_linked && pronouns.present?)
      changes.merge!(pronouns: value, updated_at: Time.current)
    end
    update_columns(changes) # rubocop:disable Rails/SkipsModelValidations
  end

  # Called by PushPronounsToSlackJob once Slack has accepted a value.
  def record_pronouns_pushed_to_slack!(value)
    update_columns(slack_pronouns: value) # rubocop:disable Rails/SkipsModelValidations
  end

  # True after a save that changed a profile field Weave shares with Slack
  # (see SlackService::PUSHED_ATTRIBUTES), for an account linked to Slack.
  def slack_profile_fields_need_push?
    slack_id.present? && saved_changes.keys.intersect?(SlackService::PUSHED_ATTRIBUTES)
  end

  private

  def lost_ability_to_authenticate?
    (saved_change_to_locked_at? || saved_change_to_status?) && !can_authenticate?
  end

  # Noted before each save, not read from saved_changes after commit: another
  # save in the same transaction (after_create callbacks do one) would replace
  # saved_changes and hide the change.
  def note_system_group_attribute_changes
    return unless new_record? || SystemGroups::ATTRIBUTES.any? { |attribute| will_save_change_to_attribute?(attribute) }

    @system_group_attributes_changed = true
  end

  # Keeps the system groups (staff, board, ...) in line with this user's
  # attributes. Runs in the same request, so access follows the change at once.
  def sync_system_groups
    @system_group_attributes_changed = false
    SystemGroups.sync(self)
  end

  def pronouns_need_push?
    return false if slack_id.blank?

    saved_change_to_pronouns? || (saved_change_to_slack_id? && pronouns.present?)
  end

  def push_pronouns_to_slack
    PushPronounsToSlackJob.perform_later(id)
  end

  # A new p_id (regen_pid) goes out as `previous_id`, so a service can move
  # its record to the new ID. The queued deliveries follow the new ID too.
  def emit_user_updated
    data = WebhookPayloads.user(self).merge(changed: WebhookPayloads.changed_user_fields(saved_changes))
    if saved_change_to_p_id?
      previous_id = p_id_before_last_save
      data[:user][:previous_id] = previous_id
      WebhookDelivery.where(subject_id: previous_id).update_all(subject_id: p_id) # rubocop:disable Rails/SkipsModelValidations
    end
    WebhookDispatcher.emit("user.updated", data)
  end

  # The queued user.created and user.updated deliveries hold the name and
  # email of the account. Cancel them: only the ID goes out from now on. Then
  # unlink the delivery log from the ID, so it no longer ties the deleted
  # account to its activity.
  def emit_user_deleted
    WebhookDispatcher.cancel_pending_for(p_id, events: %w[user.created user.updated])
    return emit_user_merged if merged_into

    # A service that did not follow a merge still knows this person by the
    # old ID, so it gets a user.deleted for that one too.
    [p_id, *@merged_p_ids].each { |id| WebhookDispatcher.emit("user.deleted", WebhookPayloads.deleted_user(id)) }
    WebhookDelivery.where(subject_id: p_id).update_all(subject_id: nil) # rubocop:disable Rails/SkipsModelValidations
  end

  # The person is still here, under the other ID (see emit_user_updated for
  # the same move after regen_pid).
  def emit_user_merged
    WebhookDispatcher.emit("user.merged", WebhookPayloads.merged_user(self, into: merged_into))
    WebhookDelivery.where(subject_id: p_id).update_all(subject_id: merged_into.p_id) # rubocop:disable Rails/SkipsModelValidations
  end

  # A request to merge this account that did not complete goes with it.
  def forget_account_merges
    @merged_p_ids = account_merges.pluck(:merged_p_id)
    AccountMerge.where(merged_user_id: id).where.not(status: "completed").delete_all
  end

  def generate_confirmation_token
    self.confirmation_token = SecureRandom.urlsafe_base64(32)
  end

  # Starts the retention clock (GuardianConsent::KEEP_AFTER_ACCOUNT_DELETION).
  # The foreign key then empties user_id when the user row goes.
  def identity_attributes_changed?
    saved_change_to_birthday? || saved_change_to_legal_first_name? || saved_change_to_legal_last_name?
  end

  def require_reverification_for_identity_change
    reason = saved_change_to_birthday? ? "birthday_changed" : "legal_name_changed"
    VerificationFlow.require_reverification(self, reason:)
  end

  def mark_guardian_consents_account_deleted
    guardian_consents.update_all(account_deleted_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  def fold_demographics = DemographicsVault.fold!(self)

  def mark_verifications_account_deleted
    verifications.where(account_deleted_at: nil).update_all(account_deleted_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
  end

  private

  def admin_override_pretend?
    ["admin"].include?(self.access_level)
  end

  def make_trusted!
    trusted!
  end

  def make_admin!
    admin!
  end

  def make_superadmin!
    superadmin!
  end

  def make_owner!
    owner!
  end

  def remove_trusted!
    user!
  end

  private

  def identity_roles_need_identity_team
    return if identity_team

    errors.add(:identity_key_holder, "needs identity team membership") if identity_key_holder
    errors.add(:identity_lead, "needs identity team membership") if identity_lead
  end

  # At most break_glass.max_key_holders (3) key holders; any 2 approve a request.
  def identity_key_holder_limit
    others = User.identity_key_holders.where.not(id:).count
    return if others < VerificationSettings.max_key_holders

    errors.add(:identity_key_holder, "can't be added: there are already #{others} key holders")
  end

  def pending_role_changes? = @pending_role_changes.present?

  # A staged grant of a role the user does not hold yet.
  def pending_role_grant?(key)
    return false unless @pending_role_changes&.[](key)

    new_record? || active_user_roles.none? { |assignment| assignment.role.key == key && assignment.scope.nil? }
  end

  # Applies the changes staged by the compatibility setters. Grants run
  # required roles first (verifier before key holder). A revoke also revokes
  # the roles that require it.
  def apply_pending_role_changes
    changes = @pending_role_changes
    @pending_role_changes = nil
    reload_roles!
    grants, revokes = changes.partition { |_key, value| value }
    revokes.map(&:first).each { |key| RoleGrants.revoke!(self, key, reason: "set through User##{LEGACY_ROLE_COLUMNS.key(key)}=") }
    grants.map(&:first).sort_by { |key| RoleRegistry.fetch(key).requires.size }.each do |key|
      RoleGrants.grant!(self, key, reason: "set through User##{LEGACY_ROLE_COLUMNS.key(key)}=")
    end
  rescue RoleGrants::Error => error
    errors.add(:base, error.message)
    raise ActiveRecord::RecordInvalid, self
  end

  def revoke_roles_for_deletion
    RoleGrants.revoke_all!(self, reason: "The account was deleted.") if persisted?
  end

  def birthday_plausible
    return if birthday.between?(Date.new(1900, 1, 1), Date.current)

    errors.add(:birthday, "is not a real date of birth")
  end

  def old_enough_to_sign_up
    return unless under_minimum_age?

    errors.add(:birthday, "shows you are under #{MINIMUM_AGE}. You must be #{MINIMUM_AGE} or older to join Patchwork Labs.")
  end

  def validate_phone_number
    return if Phonelib.parse(phone_number).valid?

    errors.add(:phone_number, "is not a valid phone number (include your area code)")
  end

  def parse_phone_number
    return if phone_number.blank?

    parsed = Phonelib.parse(phone_number)
    self.phone_number = parsed.full_e164 if parsed.valid?
  end

  def password_complexity
    return if password.blank?

    errors.add(:password, "must contain at least one uppercase letter") unless password.match(/[A-Z]/)
    errors.add(:password, "must contain at least one lowercase letter") unless password.match(/[a-z]/)
    errors.add(:password, "must contain at least one number") unless password.match(/\d/)
    errors.add(:password, "must contain at least one special character (!@#$%^&*()_+-=[]{}|;:,.<>?)") unless password.match(/[!@#$%^&*()_+\-=\[\]{}|;:,.<>?]/)
  end

  def generate_p_id(hex_length: 9)
    # Generates a global unique ID for the user.
    # Format: PWL{random digit}{hex_length random hex characters, all uppercase}
    # Example: PWL5A1B2C3D4 (SPWL5A1B2C3D4 on staging)

    numeric_first = SecureRandom.random_number(10).to_s
    bytes_needed = (hex_length / 2.0).ceil
    hex_chars = SecureRandom.hex(bytes_needed).upcase[0, hex_length]
    self.p_id ||= "#{Weave.p_id_prefix}#{numeric_first}#{hex_chars}"
  end

  def set_address_types
    shipping_address&.address_type = "Shipping" if shipping_address.present?
    billing_address&.address_type = "Billing" if billing_address.present?
  end

  def email_not_claimed_by_another_user
    return if email.blank?

    claimed = EmailAddress.where(email: email)
    claimed = claimed.where.not(user_id: id) if id.present?
    errors.add(:email, "has already been taken") if claimed.exists?
  end

  def email_domain_not_blocked
    errors.add(:email, SIGNUP_BLOCKED_MESSAGE) if Weave.signup_blocked?(email)
  end

  def email_deliverable
    return if email.blank? || errors.include?(:email)

    errors.add(:email, UNDELIVERABLE_MESSAGE) unless EmailDeliverability.deliverable?(email)
  end

  def create_primary_email_address
    email_addresses.create!(email: email, is_primary: true, confirmed_at: email_confirmed_at)
  end

  # Mirror users.email (and its confirmation state) into email_addresses so the
  # row matching the canonical address is always the confirmed/primary one.
  # When the email changes, the old address is kept as a secondary.
  def sync_primary_email_address
    transaction do
      address = email_addresses.find_or_initialize_by(email: email)
      # Clear any other primary first so the partial unique index isn't violated.
      email_addresses.where(is_primary: true).where.not(id: address.id).update_all(is_primary: false) # rubocop:disable Rails/SkipsModelValidations
      address.is_primary = true
      # Never downgrade an already-confirmed address (e.g. a Slack-driven email
      # change resets email_confirmed_at, but the address may already be proven).
      unless email_confirmed_at.nil? && address.confirmed_at.present?
        address.confirmed_at = email_confirmed_at
      end
      address.confirmation_token = nil if address.confirmed_at.present?
      address.save!
    end
  end

end
