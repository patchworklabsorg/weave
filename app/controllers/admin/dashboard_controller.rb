# frozen_string_literal: true

class Admin::DashboardController < Admin::BaseController
  keyboard_hint :list, only: :index

  before_action { authorize :page, :dashboard? }

  def index
    @users_count = User.count
    @admin_count = User.admin.count
  end

end
