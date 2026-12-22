# frozen_string_literal: true

# What an acting admin may see and change about a user in the admin panel.
# Roles rank user < admin < superadmin < owner.
#
# Anyone in the admin panel may manage themselves and users strictly below
# them, and nobody else. Editing is not limited to role: changing a user's
# email is enough to take over their account, because magic links go to
# whatever address is on file. So a peer or superior must be out of reach
# entirely, not just their role.
#
# Role and password are privileged on top of that: only a superadmin or owner
# who outranks the target may change them, and never on their own account.
# Owners may grant any role (someone has to be able to appoint owners);
# everyone else only roles strictly below their own.
#
# Board membership is a role with its own grant rule (config/roles.yml): see
# RoleGrants and change_board?.
class Admin::UserPolicy < Admin::BasePolicy
  # The index lists everyone, the scope only the users whose page opens.
  def index? = admin?

  # An owner opens every page. Everyone else opens their own and those of
  # users below them.
  def show? = admin? && (own_account? || owner? || outranks_record?)

  # Give a reason and see the member's sensitive details for a day (see
  # SensitiveDataAccess).
  def break_glass? = show?

  # Which role and password the new user may get: assign_role? and
  # change_password?.
  def create? = admin?

  def manage? = admin? && (own_account? || outranks_record?)

  def update? = manage?

  # Only members can be impersonated, never another admin.
  def impersonate? = may_impersonate? && !own_account? && !record.admin?

  # Whether the user may impersonate anyone at all.
  def may_impersonate? = superadmin? && user.can_authenticate?

  # The old Weave ID stops working everywhere, so only an owner replaces one.
  def regen_pid? = owner? && manage?

  def invite_to_slack? = admin?

  # Decides who can sign in to apps.
  def code_of_conduct_exemption? = superadmin?

  # Role names the user may give the record, in rank order. Empty when they
  # may not change its role at all.
  def assignable_roles
    return [] unless privileged?

    User.roles.keys.select { |role| owner? || User.roles[role] < rank(user) }
  end

  def assign_role?(role) = assignable_roles.include?(role.to_s)

  def change_password? = privileged?

  # Board membership drives identity team governance: a board member approves
  # a new verifier, and the whole board approves a key holder change (see
  # IdentityGovernance). Only an owner changes it, so an admin can't put
  # themselves or a friend on the board, or empty it to approve alone. Each
  # change is logged and the board is told. Any owner changes it for any
  # person, other owners too (the any_owner rule in config/roles.yml): it
  # skips the peer rule of manage?. An owner may mark their own account:
  # that adds an approver, and nobody approves their own proposal.
  def change_board? = RoleGrants.allowed_now?(user, record, "board", :grant)

  def resend_guardian_consent? = manage?

  # Revoking or verifying a consent decides who can use apps.
  def decide_guardian_consent? = superadmin? && manage?

  # Consent given on paper. Nobody records it for their own account.
  def record_guardian_consent? = decide_guardian_consent? && !own_account?

  # The parents and guardians on file, and their choice about the monthly
  # report. It gives no access to anything, so any admin above the member can.
  def manage_guardian_contacts? = manage? && !own_account?

  # Nobody sees their own score, staff included: a visible score is a score
  # people optimize. ThreadCount::Ledger has the rules for one entry.
  def thread_count? = show? && !own_account?

  # The entries that the score is made of.
  def thread_count_entries? = superadmin? && thread_count?

  # A deduction is only for members below the admin's own access level.
  def deduct_thread_count? = manage? && thread_count?

  # Any admin gets to the form. KnotGrants decides per program: its patch
  # lead or an owner.
  def program_grants? = admin?

  # Staging only, for an owner.
  def set_staging_test_state? = StagingTestStates.allowed?(user)

  # The users that show? allows, in SQL. Keep the two the same.
  class Scope < Admin::BasePolicy::Scope
    def resolve
      return super if !user&.admin? || user.owner?

      below = User.roles.values.select { |rank| rank < User.roles.fetch(user.role) }
      super.where(role: below).or(super.where(id: user.id))
    end

  end

  private

  def privileged? = superadmin? && !own_account? && outranks_record?

  def own_account? = user == record

  def outranks_record? = rank(user) > rank(record)

  def rank(person) = User.roles.fetch(person.role.to_s, 0)

end
