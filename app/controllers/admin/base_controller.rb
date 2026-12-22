# frozen_string_literal: true

class Admin::BaseController < ApplicationController
  include EnsureEnabled
  include KeyboardHints

  before_action :authenticate_user!
  before_action :require_admin

  layout "admin"

  keyboard_hint :back
  keyboard_hint :command_bar

  private

  def require_admin
    return if current_user&.admin?

    redirect_to login_path, alert: "You are not authorized to access this page"
  end

end
