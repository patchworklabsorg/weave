# frozen_string_literal: true

# Gives a user or a group a permission on a group, or takes it away (see
# GroupGrant). Superadmin only, for the reason given in
# Admin::GroupsController.
class Admin::GroupGrantsController < Admin::BaseController
  before_action :require_superadmin
  before_action :set_group

  def create
    grantee = find_grantee
    return redirect_to(grants_path, alert: "No user or group matches that.") unless grantee

    grant = @group.grants.build(grantee:, permission: grant_params[:permission], recursive: grant_params[:recursive] == "1",
                                expires_at: form_time(grant_params[:expires_at]), created_by: current_user)
    if save_grant(grant)
      redirect_to grants_path, notice: "The permission was given to #{grantee_label(grantee)}."
    else
      redirect_to grants_path, alert: grant.errors.full_messages.to_sentence
    end
  end

  def destroy
    grant = @group.grants.find_by_public_param!(params[:id])
    grant.destroy!
    redirect_to grants_path, notice: "The permission was taken from #{grantee_label(grant.grantee)}."
  end

  private

  # An expired grant waits for ExpireGroupMembershipsJob. It must not stop a
  # new one.
  def save_grant(grant)
    GroupGrant.transaction do
      @group.grants.expired.where(grantee: grant.grantee, permission: grant.permission).find_each(&:destroy!)
      grant.save
    end
  rescue ActiveRecord::RecordNotUnique
    grant.errors.add(:base, "They already have this permission")
    false
  end

  def grants_path = admin_group_path(@group, anchor: "grants")

  def set_group
    @group = Group.find_by!(slug: params[:group_id])
  end

  def grant_params
    params.require(:group_grant).permit(:email, :grantee_group_id, :permission, :recursive, :expires_at)
  end

  # The email wins when both are filled in.
  def find_grantee
    return User.find_for_any_email(grant_params[:email]) if grant_params[:email].present?

    Group.find_by_public_id(grant_params[:grantee_group_id].to_s) if grant_params[:grantee_group_id].present?
  end

  def grantee_label(grantee) = grantee.is_a?(Group) ? "the #{grantee.name} group" : grantee.full_name

  def require_superadmin
    return if current_user.superadmin?

    redirect_to admin_groups_path, alert: "Only a superadmin can change groups."
  end

end
