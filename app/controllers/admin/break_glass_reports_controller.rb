# frozen_string_literal: true

# The board report of break-glass access for one month (see
# BreakGlassReport). The identity team and board members can read it.
# BreakGlassBoardReportJob emails it to the board each month.
class Admin::BreakGlassReportsController < Admin::BaseController
  before_action { authorize :page, :break_glass_report? }

  def show
    month = begin
      Date.iso8601(params[:month].to_s)
    rescue Date::Error
      Date.current
    end
    @report = BreakGlassReport.new(month)
  end

  private

  def refusal(_query) = [admin_root_path, "Only the identity team and the board can open this report."]

end
