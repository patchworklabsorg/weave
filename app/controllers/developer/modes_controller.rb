# frozen_string_literal: true

# A member turns their developer mode on or off (see DeveloperMode).
class Developer::ModesController < Developer::BaseController
  def update
    authorize_app Doorkeeper::Application, :index?
    enabled = ActiveModel::Type::Boolean.new.cast(params.expect(:enabled)) || false
    DeveloperMode.set!(current_user, enabled:)
    redirect_to developer_apps_path, notice: enabled ? "Developer mode is on." : "Developer mode is off. Your apps keep working."
  end

end
