# frozen_string_literal: true

# The delete-time aggregates for funder reports: counts of departed members,
# after small-count suppression (see DeleteTimeAggregates). Never a row per
# person.
class Admin::DeleteTimeAggregatesController < Admin::BaseController
  before_action { authorize :page, :delete_time_aggregates? }

  def show
    @report = DeleteTimeAggregates.report
  end

end
