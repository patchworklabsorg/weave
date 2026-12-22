# frozen_string_literal: true

class Admin::UsersController < Admin::BaseController
  keyboard_hint :list, only: :index

  # Shown and changed only after the admin breaks the glass (see
  # SensitiveDataAccess).
  SENSITIVE_FIELDS = %i[legal_first_name legal_last_name phone_number birthday].freeze

  before_action :set_user, only: [:show, :edit, :update, :impersonate, :regen_pid, :invite_to_slack, :code_of_conduct_exemption]
  before_action :ensure_can_view_user, only: [:show]
  before_action :ensure_can_manage_user, only: [:edit, :update, :regen_pid]
  before_action :ensure_can_impersonate, only: [:impersonate]
  before_action :ensure_not_already_impersonating, only: [:impersonate]
  before_action :require_superadmin, only: [:regen_pid, :code_of_conduct_exemption]
  before_action :require_reason, only: [:regen_pid, :code_of_conduct_exemption]
  skip_before_action :authenticate_user!, only: [:stop_impersonating]
  skip_before_action :require_admin, only: [:stop_impersonating]
  helper_method :admin_permissions_for, :glass_broken?, :open_access

  def index
    @users = User.all

    if params[:search].present?
      search_term = "%#{User.sanitize_sql_like(params[:search].to_s.strip)}%"
      @users = @users.where(
        "first_name ILIKE :t OR last_name ILIKE :t OR email ILIKE :t OR p_id ILIKE :t OR (first_name || ' ' || last_name) ILIKE :t",
        t: search_term
      )
    end

    @users = @users.order(created_at: :desc)
  end

  def show
    @sensitive_data_accesses = @user.sensitive_data_accesses.includes(:admin).recent_first.limit(50)
    @impersonations = Impersonation.where(user: @user).includes(:admin).recent_first.limit(50)
    @impersonation_action_counts = Impersonation::Action.where(impersonation: @impersonations).group(:impersonation_id).count
    @shipping_address_reads = LockboxAudit.shipping_address_reads.where(subject: @user).includes(:viewer).recent_first.limit(50)
    @selvage_url = SelvageLink.url_for(@user) if SelvageLink.visible_to?(current_user)
  end

  def new
    @user = User.new
  end

  def create
    @user = User.new(user_params)
    @user.skip_signup_blocklist = true
    privileged_attributes_allowed = assign_privileged_attributes

    # New users sign in by magic link. The model requires a password, so give
    # them a random one unless a superadmin set one.
    if @user.password.nil?
      random_password = User.generate_secure_password
      @user.password = random_password
      @user.password_confirmation = random_password
    end

    if privileged_attributes_allowed && @user.save
      redirect_to admin_users_path, notice: "The user was created."
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    attributes = glass_broken? ? user_params : user_params.reject { |key, _| sensitive_field?(key) }
    # An admin changes their own email on their profile, where it needs a
    # step-up (see EmailAddressesController).
    @user.assign_attributes(@user == current_user ? attributes.except(:email) : attributes)

    if sensitive_fields_allowed? && assign_privileged_attributes && reason_given? && @user.valid? && reset_directory_password && save_with_activity
      # Pushed from here, not a model callback, so the Slack sync's own
      # writes are not sent back to Slack.
      PushSlackProfileFieldsJob.perform_later(@user.id) if @user.slack_profile_fields_need_push?
      redirect_to admin_user_path(@user), notice: "The user was updated."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def impersonate
    Rails.logger.info "Attempting to impersonate user #{@user.id} as admin #{current_user.id}"

    if @user.is_impersonatable?(current_user)
      Rails.logger.info "Impersonation allowed, setting session variables"
      impersonation = Impersonation.start!(admin: current_user, user: @user, request: request)
      session[:admin_id] = current_user.id
      session[:user_id] = @user.id
      session[:impersonation_id] = impersonation.id
      Rails.logger.info "Session set: admin_id=#{session[:admin_id]}, user_id=#{session[:user_id]}"

      # Clear the current_user cache to force reload
      @current_user = nil

      flash[:notice] = "Now impersonating #{@user.full_name}"
      redirect_to root_path
    else
      Rails.logger.warn "Impersonation denied for user #{@user.id} by admin #{current_user.id}"
      Impersonation.start!(admin: current_user, user: @user, request: request, denied: true)
      redirect_to admin_users_path, alert: "Cannot impersonate this user"
    end
  end

  def stop_impersonating
    Rails.logger.info "Stop impersonating called. Current session: admin_id=#{session[:admin_id]}, user_id=#{session[:user_id]}"

    if session[:admin_id]
      admin_user = User.find(session[:admin_id])
      Rails.logger.info "Found admin user: #{admin_user.full_name} (#{admin_user.id})"

      end_impersonation("stopped")
      session[:user_id] = session[:admin_id]
      session.delete(:admin_id)

      Rails.logger.info "Session reset. New session: admin_id=#{session[:admin_id]}, user_id=#{session[:user_id]}"
      redirect_to admin_root_path, notice: "Stopped impersonating. Welcome back, #{admin_user.full_name}!"
    else
      Rails.logger.warn "No admin_id in session, cannot stop impersonating"
      redirect_to admin_root_path, alert: "You are not currently impersonating anyone"
    end
  end

  def regen_pid
    old_pid = @user.p_id
    # Recorded first: regen_pid can queue a job, which a rollback can't undo.
    new_pid = User.transaction do
      AdminActivity.record!(@user, :admin_regenerate_weave_id, by: current_user, reason: change_reason, changed_fields: %w[p_id])
      @user.regen_pid
    end

    Rails.logger.info "Owner #{current_user.email} regenerated p_id for user #{@user.email}: #{old_pid} -> #{new_pid}"

    redirect_to admin_user_path(@user), notice: "The Weave ID changed from #{old_pid} to #{new_pid}."
  rescue => e
    Rails.logger.error "Failed to regenerate p_id for user #{@user.email}: #{e.message}"
    redirect_to admin_user_path(@user), alert: "Failed to regenerate p_id: #{e.message}"
  end

  def invite_to_slack
    resend = @user.slack_invited_at.present?
    InviteToSlackJob.perform_later(@user.id, resend: resend)
    verb = resend ? "Re-invited" : "Invited"
    redirect_to admin_user_path(@user), notice: "#{verb} #{@user.email} to Slack (queued)."
  end

  # Lets one user use apps without accepting the code of conduct, or takes
  # that away (see AppAccess). Superadmin only: this decides who can sign in to
  # apps.
  def code_of_conduct_exemption
    exempt = ActiveModel::Type::Boolean.new.cast(params.require(:exempt))
    action = exempt ? :admin_grant_code_of_conduct_exemption : :admin_remove_code_of_conduct_exemption
    User.transaction do
      @user.update!(code_of_conduct_exempt: exempt)
      AdminActivity.record!(@user, action, by: current_user, reason: change_reason) if @user.saved_change_to_code_of_conduct_exempt?
    end
    RevokeLostAppAccessJob.perform_later(user_id: @user.id) unless exempt
    redirect_to admin_user_path(@user),
                notice: exempt ? "#{@user.full_name} can use apps without accepting the Code of Conduct." : "#{@user.full_name} must accept the Code of Conduct to use apps."
  end

  private

  def ensure_can_impersonate
    return if current_user.superadmin? && current_user.can_impersonate?

    Impersonation.start!(admin: current_user, user: @user, request: request, denied: true)
    redirect_to admin_users_path, alert: "You don't have permission to impersonate users"
  end

  def ensure_not_already_impersonating
    return unless impersonating?

    redirect_to admin_users_path, alert: "You cannot impersonate while already impersonating another user. Stop impersonating first."
  end

  # Why the admin makes this change (see AdminActivity).
  def change_reason = params[:reason].to_s.strip.first(AdminActivity::REASON_MAX_LENGTH)

  def reason_given?
    return true if change_reason.present?

    @user.errors.add(:base, AdminActivity::REASON_REQUIRED)
    false
  end

  # For the actions with no form page to show the error on.
  def require_reason
    return if change_reason.present?

    redirect_to admin_user_path(@user), alert: AdminActivity::REASON_REQUIRED
  end

  # The save and its activity event, or neither. A save that changes nothing
  # leaves no event.
  def save_with_activity
    User.transaction do
      next false unless @user.save

      # The form posts "" for each empty field, so nil to "" is not a change.
      fields = @user.saved_changes.reject { |_name, values| values.all?(&:blank?) }.keys - AdminActivity::IGNORED_FIELDS
      fields << "password" if @directory_password_reset
      AdminActivity.record!(@user, :admin_update, by: current_user, reason: change_reason, changed_fields: fields) if fields.any?
      true
    end
  end

  def set_user
    @user = User.find_by!(p_id: params[:id])
  end

  def require_superadmin
    return if current_user&.superadmin?

    redirect_to admin_users_path, alert: "Only superadmins can perform this action"
  end

  # The admin may see @user's sensitive details now: their own, or a member's
  # after a manual break-glass in the last day.
  def glass_broken? = @user == current_user || open_access.present?

  def open_access
    return @open_access if defined?(@open_access)

    @open_access = SensitiveDataAccess.open_for(admin: current_user, user: @user)
  end

  # The edit form leaves these fields out while the glass is not broken, so
  # they arrive only when the access ended while the form was open.
  def sensitive_fields_allowed?
    return true if glass_broken? || params[:user].keys.none? { |key| sensitive_field?(key) }

    @user.errors.add(:base, "Your access to the sensitive details ended, so nothing was saved. Break the glass on the user page again.")
    false
  end

  # Also the parts of a date, for example "birthday(1i)", which permit lets
  # through with the field.
  def sensitive_field?(key) = SENSITIVE_FIELDS.include?(key.to_s[/\A[^(]*/].to_sym)

  def admin_permissions_for(user)
    UserAdminPermissions.new(current_user, user)
  end

  def ensure_can_view_user
    return if admin_permissions_for(@user).view?

    redirect_to admin_users_path, alert: "You don't have permission to view this user"
  end

  def ensure_can_manage_user
    return if admin_permissions_for(@user).manage?

    redirect_to admin_users_path, alert: "You can only manage users below your own access level"
  end

  # Fields any admin who may manage the target can set. Role and password are
  # deliberately absent: see assign_privileged_attributes.
  def user_params
    params.require(:user).permit(
      :first_name, :last_name, :legal_first_name, :legal_last_name, :email, :pronouns, :phone_number, :birthday,
      # Staff, contractor and board are roles now. They change through the
      # roles section of the user page (Admin::RoleAssignmentsController),
      # which applies the grant rules of config/roles.yml.
      # Manager relationship
      :manager_id,
      # Slack API-editable fields
      :slack_title, :slack_city, :slack_state, :slack_country,
      :slack_organization, :slack_division, :slack_department, :slack_cost_center
    )
  end

  # Role and password are read outside the permit list because what may be
  # assigned depends on who is acting on whom (UserAdminPermissions). A request
  # asking for more than that is rejected as a whole rather than partly applied.
  # Returns false, with errors on @user, when rejected.
  def assign_privileged_attributes
    submitted = params.require(:user)
    permissions = admin_permissions_for(@user)
    requested_role = submitted[:role]

    if submitted.key?(:role) && requested_role.to_s != @user.role
      return reject_privileged_change(:role, "is not one you can assign") unless permissions.assign_role?(requested_role)

      @user.role = requested_role.to_s
    end

    if submitted[:password].present?
      return reject_privileged_change(:password, "can only be set by a superadmin or owner who outranks this user") unless permissions.change_password?

      if @user.persisted? && directory_password_user?
        # AD holds this user's password (see DirectoryPasswords). It goes to
        # AD in #reset_directory_password, never to the Weave database.
        unless submitted[:password].to_s == submitted[:password_confirmation].to_s
          @user.errors.add(:password_confirmation, "doesn't match Password")
          return false
        end
        @directory_password = submitted[:password].to_s
      else
        @user.password = submitted[:password].to_s
        @user.password_confirmation = submitted[:password_confirmation].to_s
      end
    end

    true
  end

  def directory_password_user?
    DirectoryPasswords.directory_user?(@user)
  rescue ActiveDirectory::Unavailable
    # Fail closed: without AD, Weave can't tell whether the password lives
    # there, so it sets neither (see #reset_directory_password).
    @directory_unavailable = true
    true
  end

  # An admin reset is a replace as the service account. Runs after the other
  # fields validate and before they save, so an AD refusal saves nothing.
  def reset_directory_password
    if @directory_unavailable
      @user.errors.add(:password, "was not changed: Weave can't reach Active Directory now")
      return false
    end
    return true if @directory_password.nil?

    status = DirectoryPasswords.reset(@user, @directory_password)
    @directory_password = nil
    @directory_password_reset = status == :ok
    return true if @directory_password_reset

    message = status == :policy_rejected ? "does not meet the Active Directory password policy" : "was not changed: Active Directory refused it (#{status})"
    @user.errors.add(:password, message)
    false
  end

  def reject_privileged_change(attribute, message)
    Rails.logger.warn "Admin #{current_user.id} was refused a #{attribute} change on user #{@user.id || 'new'}"
    @user.errors.add(attribute, message)
    false
  end

end
