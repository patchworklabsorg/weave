# frozen_string_literal: true

# POST /api/v1/monthly_reports
#
# An app sends one monthly report through Weave (see MonthlyReports). The token
# needs the `reports` app scope, which only a superadmin allows, because the app
# writes the words of an email from Patchwork Labs.
#
# Params: kind, reference, subject, blocks (see ReportContent), and `sub` (the
# Weave ID) or, for a partner, `to` and optionally `pdf` ({ name, data }).
#
# The answer never has an address. For a guardian's report it is always the same,
# because how many emails go out would tell the app about the family.
module Api
  module V1
    class MonthlyReportsController < Directory::BaseController
      self.app_scope = "reports"

      def create
        return render(json: { error: "reports_off", error_description: "Weave has no reply address for reports yet" }, status: :service_unavailable) unless ::MonthlyReports.on?

        problem = params_problem
        return invalid([problem]) if problem

        result = ::MonthlyReports.request(application: current_application, kind:, reference: params[:reference], content:, user: @user, to: @to)
        return invalid(result.errors) unless result.success?

        result = ::MonthlyReports::Result.new if kind == "guardian"
        render json: { queued: result.queued, sent: result.sent, skipped: result.skipped }, status: :accepted
      end

      private

      def kind = params[:kind].to_s

      def params_problem
        return "kind must be one of #{::MonthlyReports::KINDS.join(', ')}" unless ::MonthlyReports::KINDS.include?(kind)
        return "reference must be 1 to 200 characters" unless params[:reference].is_a?(String) && params[:reference].length.between?(1, 200)
        return "only a partner report has a pdf" if params[:pdf].present? && kind != "partner"

        kind == "partner" ? partner_problem : user_problem
      end

      def partner_problem
        @to = params[:to].to_s.strip.downcase
        "to must be an email address" unless ValidatesEmailFormatOf.validate_email_format(@to).nil?
      end

      # An unknown ID gives the same answer as a person with nothing to send.
      def user_problem
        return "sub is missing" if params[:sub].blank?

        @user = User.for_weave_id(params[:sub].to_s.upcase)
        nil
      end

      def content
        ReportContent.new(application: current_application, subject: params[:subject], blocks: plain(params[:blocks]), pdf: plain(params[:pdf]))
      end

      # ReportContent reads only the fields it knows.
      def plain(value)
        case value
        when ActionController::Parameters then value.to_unsafe_h
        when Array then value.map { |item| plain(item) }
        else value
        end
      end

      def invalid(errors)
        render json: { error: "invalid_request", error_description: errors.to_sentence }, status: :unprocessable_content
      end

    end
  end
end
