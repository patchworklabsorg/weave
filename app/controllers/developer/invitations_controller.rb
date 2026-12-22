# frozen_string_literal: true

# A member answers an invitation to manage an app (see
# DeveloperAppInvitations). /developer/apps lists the open ones.
class Developer::InvitationsController < Developer::BaseController
  before_action :set_invitation

  rescue_from DeveloperAppInvitations::Error do |error|
    redirect_to developer_apps_path, alert: error.message
  end

  def accept
    DeveloperAppInvitations.accept!(@invitation, user: current_user)
    redirect_to developer_app_path(@invitation.application), notice: "You are now a collaborator on #{@invitation.application.name}."
  end

  def decline
    DeveloperAppInvitations.decline!(@invitation)
    redirect_to developer_apps_path, notice: "The invitation was declined."
  end

  private

  # An invitation to another address is a 404.
  def set_invitation
    @invitation = DeveloperAppCollaborator.pending_for(current_user).find_by_public_param!(params[:id])
    authorize @invitation
  end

end
