# frozen_string_literal: true

# The groups that open an app and the names the app sees for them, for the
# owners of the app (see AppAccessPolicy). AppGroupLinksController changes the
# links.
class AppAccessController < ApplicationController
  before_action :set_application
  after_action :verify_authorized

  def show
    authorize @application, policy_class: AppAccessPolicy

    @linked_groups = AppAccess.linked_groups(@application).order(:name).to_a
    @names = @application.app_group_names.index_by(&:group_id)
    @granted_ids = ApplicationAccessGrant.for_application(@application).where(grantee_type: "Group").pluck(:grantee_id)
    @role_group_ids = ApplicationRoleAssignment.for_application(@application).where(assignee_type: "Group").pluck(:assignee_id)
    mine = current_user.superadmin? ? Group.all : GroupPermissions.groups(current_user, :link_apps)
    @my_group_ids = mine.ids
    @linkable_groups = mine.purpose_access.where.not(id: @granted_ids).order(:name)
  end

  # Turns the app's own group names on or off.
  def update
    authorize @application, policy_class: AppAccessPolicy
    return redirect_to(app_access_path(@application), alert: "You can't change an app while impersonating a user.") if impersonating?

    on = ActiveModel::Type::Boolean.new.cast(params.require(:uses_group_claim_names))
    if @application.with_lock { @application.update(uses_group_claim_names: on) }
      redirect_to app_access_path(@application), notice: on ? "#{@application.name} gets its own group names now." : "#{@application.name} gets group slugs again."
    else
      redirect_to app_access_path(@application), alert: @application.errors.full_messages.to_sentence
    end
  end

  private

  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:app_id])
  end

end
