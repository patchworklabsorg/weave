# frozen_string_literal: true

# What admins did to user accounts, and why (see AdminActivity). An admin sees
# only the events about users they may view.
class Admin::AuditLogsController < Admin::BaseController
  before_action { authorize :page, :audit_log? }

  PER_PAGE = 100

  def show
    activities = AdminActivity.visible_to(current_user)
    activities = AdminActivity.search(activities, params[:search]) if params[:search].present?
    activities = activities.where(id: ...params[:before].to_i) if params[:before].present?
    rows = activities.includes(:trackable, :owner).limit(PER_PAGE + 1).to_a
    @activities = rows.first(PER_PAGE)
    @older_than = @activities.last.id if rows.size > PER_PAGE
  end

end
