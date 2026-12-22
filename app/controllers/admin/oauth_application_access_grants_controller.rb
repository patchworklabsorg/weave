# frozen_string_literal: true

# Gives a user or a group access to a restricted OAuth app, or takes it away.
# Superadmin only: a grant decides who can sign in to the app.
class Admin::OauthApplicationAccessGrantsController < Admin::BaseController
  before_action :set_application
  before_action { authorize @application, :manage_access? }

  def create
    grantee = find_grantee
    return redirect_to(admin_oauth_application_path(@application), alert: grantee_not_found_message) unless grantee

    grant = ApplicationAccessGrant.new(application: @application, grantee: grantee, created_by: current_user)

    AppGroupLinks.link!(grant, claim_name: grant_params[:claim_name])
    redirect_to admin_oauth_application_path(@application), notice: "#{grantee_label(grantee)} can use #{@application.name} now."
  rescue ActiveRecord::RecordInvalid => error
    redirect_to admin_oauth_application_path(@application), alert: error.record.errors.full_messages.to_sentence
  end

  def destroy
    grant = ApplicationAccessGrant.for_application(@application).find_by_public_param!(params[:id])
    grant.destroy!
    redirect_to admin_oauth_application_path(@application),
                notice: "Access for #{grantee_label(grant.grantee)} was removed."
  end

  private

  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:oauth_application_id])
  end

  def grant_params
    params.require(:access_grant).permit(:group_id, :email, :claim_name)
  end

  def find_grantee
    if grant_params[:group_id].present?
      Group.find_by_public_id(grant_params[:group_id].to_s)
    elsif grant_params[:email].present?
      User.find_for_any_email(grant_params[:email])
    end
  end

  def grantee_not_found_message
    grant_params[:group_id].present? ? "That group doesn't exist." : "No user has that email address."
  end

  def grantee_label(grantee)
    grantee.is_a?(Group) ? "The #{grantee.name} group" : grantee.full_name
  end

  def refusal(_query) = [admin_oauth_application_path(@application), "Only a superadmin can change who can use an app."]

end
