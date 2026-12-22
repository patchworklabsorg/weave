# frozen_string_literal: true

# An admin breaks the glass on a user page: they give a reason, and see that
# member's sensitive details for a day (see SensitiveDataAccess).
class Admin::UserSensitiveDataAccessesController < Admin::BaseController
  before_action :set_user
  before_action { authorize @user, :break_glass? }

  def create
    access = SensitiveDataAccess.new(user: @user, admin: current_user, reason: params[:reason].to_s)
    if access.save
      redirect_to admin_user_path(@user), notice: "You can see the sensitive details for 24 hours. This access is recorded."
    else
      redirect_to admin_user_path(@user), alert: "Give a reason of 10 to 500 characters to see the sensitive details."
    end
  end

  private

  def set_user
    @user = User.find_by!(p_id: params[:user_id])
  end

  def refusal(_query) = [admin_users_path, "You don't have permission to view this user"]

end
