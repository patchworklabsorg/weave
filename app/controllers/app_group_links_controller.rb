# frozen_string_literal: true

# An app owner links an access group to their app, names it for the app, or
# unlinks it (see ApplicationAccessGrantPolicy). A link can give access, so an
# admin who impersonates an owner can't do it for them.
class AppGroupLinksController < ApplicationController
  before_action :set_application
  before_action :refuse_while_impersonating
  after_action :verify_authorized
  rescue_from(ActiveRecord::RecordInvalid) { |error| back(alert: error.record.errors.full_messages.to_sentence) }

  def create
    link = ApplicationAccessGrant.new(application: @application, grantee: Group.find_by_public_param!(params.require(:group_id)), created_by: current_user)
    authorize link

    AppGroupLinks.link!(link, claim_name: params[:claim_name])
    back(notice: "#{link.grantee.name} is linked to #{@application.name} now.")
  end

  def update
    group = AppAccess.linked_groups(@application).find_by!(slug: params[:id])
    authorize ApplicationAccessGrant.new(application: @application, grantee: group)

    AppGroupLinks.rename!(@application, group, params[:claim_name])
    back(notice: "The name of #{group.name} was saved.")
  end

  def destroy
    link = ApplicationAccessGrant.for_application(@application).find_by!(grantee: Group.find_by!(slug: params[:id]))
    authorize link

    link.destroy!
    if AppAccess.linked_groups(@application).exists?(id: link.grantee_id)
      back(notice: "#{link.grantee.name} is still linked to #{@application.name} through a role. A superadmin can take the role away.")
    else
      back(notice: "#{link.grantee.name} is no longer linked to #{@application.name}.")
    end
  end

  private

  def set_application
    @application = Doorkeeper::Application.find_by_public_param!(params[:app_id])
  end

  def back(**) = redirect_to(app_access_path(@application), **)

  def refuse_while_impersonating
    back(alert: "You can't change an app while impersonating a user.") if impersonating?
  end

end
