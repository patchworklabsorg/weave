# frozen_string_literal: true

# The admin pages with no record of their own: `authorize :page, :dashboard?`.
class Admin::PagePolicy < Admin::BasePolicy
  def dashboard? = admin?

  def search? = admin?

  # AdminActivity shows only the events about users the admin may view.
  def audit_log? = admin?

  def demographics? = admin?

  def funder_reports? = admin?

  def delete_time_aggregates? = admin?

  def console_access? = admin?

  # The mounted engines (see Admin::EngineController and AdminConstraint).
  def engine? = admin?

  # Blazer runs SQL on the whole database.
  def blazer? = superadmin?

  # Granting or revoking one role has its own rule in config/roles.yml, which
  # RoleGrants applies to the role and the person.
  def role_assignments? = admin?

  def break_glass_report? = identity_team? || board?

  # Staging only, for an owner.
  def staging_mail_allowlist? = StagingTools.allowed?(user)

end
