# frozen_string_literal: true

# Finds the admin or identity page for a pasted public id ("verif_k5qx9z12"),
# for the ⌘K command bar. RECORDS maps each public id prefix to its model and
# to the page that shows the record; a record without a page of its own leads
# to the page of the record it belongs to (a session to its user).
#
# A page is returned only when the viewer may open it, so a result is never a
# dead end and says nothing about a record the viewer may not see. Each rule
# below is the rule of the controller behind the page.
#
# A new model with a public id goes in RECORDS or, when no page shows it, in
# WITHOUT_PAGE (spec/services/admin_public_id_lookup_spec.rb checks).
class AdminPublicIdLookup
  include Rails.application.routes.url_helpers

  Entry = Data.define(:model, :noun, :page, :subject)
  Page = Data.define(:allowed, :name, :path)
  Result = Data.define(:record, :noun, :name, :path)

  RECORDS = {
    # The user page
    "usr"     => ["User", "User", :user, :itself],
    "usess"   => ["User::Session", "Session", :user, :user],
    "pkey"    => ["User::Passkey", "Passkey", :user, :user],
    "eml"     => ["EmailAddress", "Email address", :user, :user],
    "emc"     => ["EmailChangeRequest", "Email change", :user, :user],
    "social"  => ["SocialProfile", "Social profile", :user, :user],
    "urol"    => ["UserRole", "Role", :user, :user],
    "gcon"    => ["GuardianConsent", "Guardian consent", :user, :user],
    "gctc"    => ["GuardianContact", "Parent or guardian", :user, :user],
    "takeout" => ["TakeoutRequest", "Data export", :user, :user],
    "sda"     => ["SensitiveDataAccess", "Access to sensitive details", :user, :user],
    "merge"   => ["AccountMerge", "Account merge", :account_merge, :itself],
    "imp"     => ["Impersonation", "Impersonation", :impersonation, :itself],
    "tce"     => ["ThreadCount::Entry", "Thread Count entry", :thread_count, :user],
    # Groups, apps, patches
    "grp"     => ["Group", "Group", :group, :itself],
    "gmem"    => ["Group::Membership", "Group membership", :group, :group],
    "gnest"   => ["GroupNesting", "Group inside a group", :group, :parent_group],
    "ggr"     => ["GroupGrant", "Permission on a group", :group, :group],
    "app"     => ["Doorkeeper::Application", "OAuth app", :application, :itself],
    "arole"   => ["ApplicationRole", "App role", :application, :application],
    "aras"    => ["ApplicationRoleAssignment", "App role assignment", :application, ->(assignment) { assignment.role&.application }],
    "aag"     => ["ApplicationAccessGrant", "App access grant", :application, :application],
    "aown"    => ["AppOwner", "App owner", :application, :application],
    "dcol"    => ["DeveloperAppCollaborator", "App collaborator", :application, :application],
    "areq"    => ["AccessRequest", "Access request", :application, :application],
    "rvkcall" => ["RevokerCall", "Session revoker call", :session_revoker, :revoker],
    "ptch"    => ["Patch", "Patch", :patch, :itself],
    "prole"   => ["PatchRole", "Patch role", :patch, :patch],
    "pras"    => ["PatchRoleAssignment", "Patch role assignment", :patch, ->(assignment) { assignment.role&.patch }],
    # Services
    "srvc"    => ["Service", "Service", :service, :itself],
    "skey"    => ["Service::Key", "API key", :service_key, :itself],
    "sku"     => ["Service::Key::Usage", "API key use", :service_key, :service_key],
    "swh"     => ["Service::Webhook", "Webhook", :webhook, :itself],
    "whkdlr"  => ["WebhookDelivery", "Webhook delivery", :webhook, :webhook],
    # The identity team
    "verif"   => ["Verification", "Verification", :verification, :itself],
    "vevt"    => ["VerificationEvent", "Verification event", :verification, :verification],
    "brgl"    => ["BreakGlassRecord", "Break-glass record", :verification, :verification],
    "bgdx"    => ["BreakGlassDecryption", "Break-glass decryption", :verification, ->(row) { row.break_glass_record&.verification }],
    "bgn"     => ["BreakGlassNotice", "Break-glass notice", :verification, ->(row) { row.break_glass_record&.verification }],
    "usres"   => ["ResidencyCheck", "US residency check", :residency_check, :itself],
    "knot"    => ["Knot", "Knot", :knot, :itself],
    "kreq"    => ["KnotChangeRequest", "Knot request", :knot, :knot],
    "delreq"  => ["DeletionRequest", "Deletion request", :deletion_request, :itself],
    # Governance and key custody
    "igpr"    => ["IdentityGovernanceProposal", "Governance proposal", :proposal, :itself],
    "igev"    => ["IdentityGovernanceEvent", "Governance event", :governance, :itself],
    "kset"    => ["KeyCustodyKeySet", "Key set", :key_custody, :itself],
    "hwk"     => ["IdentityHardwareKey", "Hardware key", :key_custody, :itself]
  }.transform_values { |values| Entry.new(*values) }.freeze

  # Prefixes that never resolve, and why.
  WITHOUT_PAGE = {
    "addr"  => "a member's address is not looked up by id, and each read of it is logged",
    "laud"  => "the log of encrypted reads has no page",
    "mlink" => "a sign-in link is a credential",
    "login" => "a sign-in attempt has no page",
    "ses"   => "the cookie session store has no page",
    "cnslw" => "the console sign-in page takes a code, not an id"
  }.freeze

  DELETED_ACCOUNT = "a deleted account"

  # impersonating: the viewer is the account an admin acts as. The identity
  # area refuses impersonation, so those pages are left out.
  def initialize(viewer, impersonating: false)
    @viewer = viewer
    @impersonating = impersonating
  end

  # The Result for the id, or nil when it is not a public id, matches nothing,
  # or the viewer may not open the page.
  def find(public_id)
    return unless @viewer&.admin?

    raw = public_id.to_s.strip
    weave_id = user_by_weave_id(raw)
    return weave_id if weave_id

    public_id = raw.downcase
    entry = RECORDS[public_id.split(EncodedIds.configuration.separator, 2).first]
    record = entry&.model&.constantize&.find_by_public_id(public_id)
    subject = record && entry.subject.to_proc.call(record)
    return unless subject

    page = send(:"#{entry.page}_page", subject)
    Result.new(record:, noun: entry.noun, name: page.name, path: page.path) if page&.allowed
  end

  private

  # A p_id ("PWL8724F96B89") is not an encoded id: it carries no prefix and no
  # separator, so RECORDS cannot be asked about it. The registry gives Weave the
  # pattern anyway (needle, registry/apps.json, `idPatterns`), so every bar in
  # Patchwork draws "Open PWL… in Weave" as its first row and Enter comes here.
  # The search endpoint already answers for a p_id, through User.search, which is
  # why the bar's other row worked and this one did not.
  #
  # An old p_id of an account that was merged leads to the survivor, as every
  # other Weave-ID lookup in the app does (User.for_weave_id).
  def user_by_weave_id(value)
    id = value.upcase
    return unless id.match?(User.p_id_format)

    user = User.for_weave_id(id) or return
    page = user_page(user)
    Result.new(record: user, noun: "User", name: page.name, path: page.path) if page.allowed
  end

  def user_page(user) = Page.new(view_user?(user), user.full_name, admin_user_path(user))

  def impersonation_page(impersonation)
    user = impersonation.user or return
    Page.new(view_user?(user), user.full_name, admin_user_impersonation_path(user, impersonation))
  end

  def account_merge_page(merge) = admin_page(merge, merge.merged_p_id, admin_account_merge_path(merge))

  # Nobody sees their own Thread Count (Admin::UserThreadCountsController).
  def thread_count_page(user)
    Page.new(policy(user).thread_count?, user.full_name, admin_user_thread_count_path(user))
  end

  def group_page(group) = admin_page(group, group.name, admin_group_path(group))

  def application_page(application) = admin_page(application, application.name, admin_oauth_application_path(application))

  def session_revoker_page(revoker)
    application = revoker.application
    admin_page(application, application.name, admin_oauth_application_revoker_path(application))
  end

  def patch_page(patch) = admin_page(patch, patch.name, admin_patch_path(patch))

  def service_page(service) = admin_page(service, service.name, admin_service_path(service))

  def service_key_page(key) = admin_page(key.service, key.name, admin_service_key_path(key.service, key))

  def webhook_page(webhook)
    admin_page(webhook.service, "#{webhook.service.name}, #{webhook.event_type}", admin_service_webhook_path(webhook.service, webhook))
  end

  def knot_page(knot) = Page.new(policy(knot).show?, member_name(knot.user), admin_knot_path(knot))

  def deletion_request_page(request)
    Page.new(policy(request).show?, member_name(request.user), admin_deletion_request_path(request))
  end

  def verification_page(verification)
    identity_page(@viewer.identity_team, member_name(verification.user), identity_verification_path(verification))
  end

  def residency_check_page(check)
    identity_page(@viewer.identity_team, member_name(check.user), identity_residency_check_path(check))
  end

  def proposal_page(proposal)
    identity_page(IdentityGovernance.can_view?(@viewer), member_name(proposal.subject), identity_governance_proposal_path(proposal))
  end

  def governance_page(event)
    identity_page(IdentityGovernance.can_view?(@viewer), event.kind.to_s.humanize.downcase, identity_governance_path)
  end

  def key_custody_page(record) = identity_page(KeyCustody.can_view?(@viewer), record.public_id, identity_key_custody_path)

  def admin_page(record, name, path) = Page.new(policy(record).show?, name, path)

  def identity_page(allowed, name, path) = Page.new(allowed && !@impersonating, name, path)

  def view_user?(user) = policy(user).show?

  def policy(record) = Pundit.policy!(@viewer, [:admin, record])

  def member_name(user) = user&.full_name || DELETED_ACCOUNT

end
