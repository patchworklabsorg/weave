# frozen_string_literal: true

# The owner of an app invites and removes collaborators, and a collaborator
# leaves (see DeveloperAppInvitations).
class Developer::CollaboratorsController < Developer::BaseController
  before_action :set_app

  rescue_from DeveloperAppInvitations::Error do |error|
    redirect_to developer_app_path(@app, anchor: "collaborators"), alert: error.message
  end

  # Also invites a person again who declined, or who was removed.
  def create
    authorize_app @app, :manage_collaborators?
    collaborator = DeveloperAppInvitations.invite!(@app, email: params.expect(collaborator: [:email])[:email], by: current_user)
    redirect_to developer_app_path(@app, anchor: "collaborators"), notice: "The invitation to #{collaborator.email} was sent."
  end

  def destroy
    collaborator = @app.collaborators.find_by_public_param!(params[:id])
    authorize collaborator
    leaving = collaborator.user_id == current_user.id
    was_pending = collaborator.pending?
    DeveloperAppInvitations.end!(collaborator)

    if leaving
      redirect_to developer_apps_path, notice: "You left #{@app.name}."
    elsif was_pending
      redirect_to developer_app_path(@app, anchor: "collaborators"), notice: "The invitation to #{collaborator.email} was cancelled."
    else
      redirect_to developer_app_path(@app, anchor: "collaborators"),
                  notice: "#{collaborator.user.full_name} was removed. Regenerate the client secret if they had it."
    end
  end

  private

  def set_app
    @app = find_app(params[:app_id])
  end

end
