# frozen_string_literal: true

# Names the owners of an OAuth app (see AppOwner). Superadmin only: an owner
# decides which groups the app sees.
class Admin::OauthApplicationOwnersController < Admin::BaseController
  before_action :set_application
  before_action :require_superadmin

  def create
    user = User.find_for_any_email(params.require(:owner).permit(:email)[:email])
    return back(alert: "No user has that email address.") unless user

    owner = @application.app_owners.build(user:, created_by: current_user)
    if owner.save
      back(notice: "#{user.full_name} owns #{@application.name} now.")
    else
      back(alert: owner.errors.full_messages.to_sentence)
    end
  end

  def destroy
    owner = @application.app_owners.find_by_public_param!(params[:id])
    owner.destroy!
    back(notice: "#{owner.user.full_name} no longer owns #{@application.name}.")
  end

  private

  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:oauth_application_id])
  end

  def back(**) = redirect_to(admin_oauth_application_path(@application, anchor: "owners"), **)

  def require_superadmin
    return if current_user.superadmin?

    redirect_to admin_oauth_application_path(@application), alert: "Only a superadmin can change the owners of an app."
  end

end
