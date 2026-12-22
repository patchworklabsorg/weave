# frozen_string_literal: true

# Gives a role in an OAuth app to a user or a group, or takes it away.
# Superadmin only: a role is sent to the app and gives access to it.
class Admin::OauthApplicationRoleAssignmentsController < Admin::BaseController
  before_action :set_role
  before_action { authorize @application, :manage_roles? }

  def create
    assignee = find_assignee
    return redirect_back_to_roles(alert: assignee_not_found_message) unless assignee

    assignment = @role.assignments.new(assignee: assignee, created_by: current_user)

    AppGroupLinks.link!(assignment, claim_name: assignment_params[:claim_name])
    redirect_back_to_roles(notice: "#{assignee_label(assignee)} has the #{@role.name} role now.")
  rescue ActiveRecord::RecordInvalid => error
    redirect_back_to_roles(alert: error.record.errors.full_messages.to_sentence)
  end

  def destroy
    assignment = @role.assignments.find_by_public_param!(params[:id])
    assignment.destroy!
    redirect_back_to_roles(notice: "#{assignee_label(assignment.assignee)} no longer has the #{@role.name} role.")
  end

  private

  def set_role
    @application = Doorkeeper::Application.find_by_public_param!(params[:oauth_application_id])
    @role = ApplicationRole.for_application(@application).find_by_public_param!(params[:role_id])
  end

  def assignment_params
    params.require(:assignment).permit(:group_id, :email, :claim_name)
  end

  def find_assignee
    if assignment_params[:group_id].present?
      Group.find_by_public_id(assignment_params[:group_id].to_s)
    elsif assignment_params[:email].present?
      User.find_for_any_email(assignment_params[:email])
    end
  end

  def assignee_not_found_message
    assignment_params[:group_id].present? ? "That group doesn't exist." : "No user has that email address."
  end

  def assignee_label(assignee)
    assignee.is_a?(Group) ? "The #{assignee.name} group" : assignee.full_name
  end

  def redirect_back_to_roles(**flash)
    redirect_to admin_oauth_application_path(@application, anchor: "roles"), **flash
  end

  def refusal(_query) = [admin_oauth_application_path(@application), "Only a superadmin can change the roles of an app."]

end
