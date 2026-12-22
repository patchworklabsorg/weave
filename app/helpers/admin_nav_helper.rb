# frozen_string_literal: true

# The sidebar of the admin and identity layout (shared/_sidebar) and the
# admin pages of the ⌘K command bar (shared/_command_bar): four headed
# groups. Each person sees only the groups and links they can use. A
# verifier without the admin role sees only Identity.
#
# A link is active when the current controller is one of its controllers (a
# name that ends in "*" matches as a prefix), or when the request path starts
# with the link's path (the mounted engines: jobs, Flipper, Blazer, the
# console audits).
module AdminNavHelper
  NavLink = Data.define(:label, :path, :icon, :keywords, :controllers, :prefix) do
    def active?(controller_path, request_path)
      controllers.any? { |name| name.end_with?("*") ? controller_path.start_with?(name.chomp("*")) : name == controller_path } ||
        (prefix && (request_path == path || request_path.start_with?("#{path}/")))
    end
  end

  NavGroup = Data.define(:title, :links)

  # The groups the user can see, each with at least one link.
  def admin_nav_groups(user = current_user)
    # The sidebar, the command bar and the crumb all read the groups, so build
    # them once per request and user.
    (@admin_nav_groups ||= {})[user&.id] ||= build_admin_nav_groups(user)
  end

  def build_admin_nav_groups(user)
    # An impersonating admin acts as the member, and the identity area
    # refuses impersonation, so the links would only refuse.
    return [] if user.nil? || impersonating?

    page = admin_policy(:page, user:)
    groups = [
      NavGroup.new("Identity", [
                     (if user.identity_team
                        admin_nav_entry("Verification", identity_verifications_path, :id_card, "identity id check call review",
                                        %w[verifications break_glass_records break_glass_notices], :identity)
                      end),
                     (if user.identity_team
                        admin_nav_entry("US residency", identity_residency_checks_path, :map_pin, "us residency ospool document review",
                                        %w[residency_checks], :identity)
                      end),
                     (if KeyCustody.can_view?(user)
                        admin_nav_entry("Key custody", identity_key_custody_path, :key_square, "hardware keys yubikey ceremony break-glass",
                                        %w[key_custody key_ceremonies hardware_keys key_sets], :identity)
                      end),
                     (if IdentityGovernance.can_view?(user)
                        admin_nav_entry("Governance", identity_governance_path, :landmark, "identity team board proposals",
                                        %w[governance governance_proposals team_removals], :identity)
                      end),
                     (if admin_policy(Knot, user:).index?
                        admin_nav_entry("Knot", admin_knots_path, :link, "knot hash program grants",
                                        %w[knots knot_change_requests], :admin)
                      end)
                   ]),
      NavGroup.new("People", [
                     (admin_nav_entry("Users", admin_users_path, :users, "admin people members", %w[users user_*], :admin) if admin_policy(User, user:).index?),
                     (if page.role_assignments?
                        admin_nav_entry("Staff and contractors", admin_role_assignments_path, :briefcase, "admin roles staff contractors",
                                        %w[role_assignments], :admin)
                      end),
                     (if admin_policy(AccountMerge, user:).index?
                        admin_nav_entry("Account merges", admin_account_merges_path, :git_merge, "admin duplicate accounts merge",
                                        %w[account_merges], :admin)
                      end),
                     (admin_nav_entry("Groups", admin_groups_path, :users_round, "admin teams", %w[groups group_memberships group_nestings group_grants], :admin) if admin_policy(Group, user:).index?),
                     (admin_nav_entry("Patches", admin_patches_path, :rocket, "admin grant programs ganymede quilt", %w[patches patch_roles patch_role_assignments], :admin) if admin_policy(Patch, user:).index?),
                     (if admin_policy(GuardianConsent, user:).index?
                        admin_nav_entry("Consents", admin_guardian_consents_path, :shield_check, "admin guardian minors review queue",
                                        %w[guardian_consents], :admin)
                      end),
                     (if admin_policy(GuardianContact, user:).index?
                        admin_nav_entry("Parents", admin_guardian_contacts_path, :users_round, "admin parents guardians contacts monthly reports minors",
                                        %w[guardian_contacts user_guardian_contacts], :admin)
                      end)
                   ]),
      NavGroup.new("Data", [
                     (if admin_policy(DeletionRequest, user:).index?
                        admin_nav_entry("Deletion", admin_deletion_requests_path, :trash, "deletion requests takeout retention",
                                        %w[deletion_requests delete_time_aggregates], :admin)
                      end),
                     (if page.demographics?
                        admin_nav_entry("Demographics", admin_demographics_path, :chart_pie, "demographics vault report",
                                        %w[demographics], :admin)
                      end),
                     (if page.funder_reports?
                        admin_nav_entry("Funder reports", admin_funder_reports_path, :file_chart_column, "funder report aggregates",
                                        %w[funder_reports], :admin)
                      end)
                   ]),
      NavGroup.new("System", page.dashboard? ? system_links(page) : [])
    ]
    groups.map { |group| group.with(links: group.links.compact) }.reject { |group| group.links.empty? }
  end

  def admin_nav_link_active?(link) = link.active?(controller_path, request.path)

  # The middle crumb of the top bar: the sidebar link of the section this page
  # is under, so a detail page leads back to its list. Nil on the section's
  # own page and on the home page, where the crumb would repeat the title or
  # the first crumb. A form that fails re-renders at the list URL by POST, so
  # only a GET of the list URL counts as the section's own page.
  def admin_section_crumb
    link = admin_nav_groups.flat_map(&:links).find { |entry| admin_nav_link_active?(entry) }
    return if link.nil? || link.path == admin_home_path
    return if request.get? && link.path == request.path

    link
  end

  # The identity area entry for the top bar and the home page, as
  # [label, path, icon], or nil.
  def identity_home_link(user = current_user)
    return if user.nil? || impersonating?

    if user.identity_team
      ["Verification", identity_verifications_path, :id_card]
    elsif IdentityGovernance.can_view?(user)
      ["Identity governance", identity_governance_path, :landmark]
    end
  end

  # Where the wordmark and the first crumb of the admin and identity layout
  # go. A verifier who is not an admin can't open the admin dashboard.
  def admin_home_path(user = current_user)
    return admin_root_path if admin_policy(:page, user:).dashboard?

    identity_home_link(user)&.second || root_path
  end

  private

  def system_links(page)
    [
      NavLink.new("Dashboard", admin_root_path, :layout_dashboard, "admin home", %w[admin/dashboard], false),
      admin_nav_entry("Audit log", admin_audit_log_path, :scroll_text, "admin activity reason changes who", %w[audit_logs], :admin),
      admin_nav_entry("OAuth apps", admin_oauth_applications_path, :app_window, "admin applications clients",
                      %w[oauth_applications oauth_application_roles oauth_application_role_assignments oauth_application_owners oauth_application_access_grants],
                      :admin),
      admin_nav_entry("Services", admin_services_path, :plug, "admin api keys webhooks integrations",
                      %w[services service_keys service_webhooks], :admin),
      NavLink.new("Jobs", "/admin/jobs", :activity, "admin mission control queue", [], true),
      NavLink.new("Feature flags", "/admin/flipper", :flag, "admin flipper", [], true),
      (NavLink.new("Blazer", "/admin/blazer", :database, "admin sql queries reports", [], true) if page.blazer?),
      NavLink.new("Console audits", "/admin/console", :terminal, "admin audits1984", [], true),
      admin_nav_entry("Console sign-in", admin_console_access_path, :key_round, "admin production console dbconsole code",
                      %w[console_access], :admin),
      (if page.staging_mail_allowlist?
         admin_nav_entry("Staging mail allowlist", admin_staging_mail_allowlist_entries_path, :mail_check,
                         "staging email allowlist whitelist testers", %w[staging_mail_allowlist_entries], :admin)
       end)
    ]
  end

  def admin_nav_entry(label, path, icon, keywords, controllers, namespace)
    NavLink.new(label, path, icon, keywords, controllers.map { |name| "#{namespace}/#{name}" }, false)
  end
end
