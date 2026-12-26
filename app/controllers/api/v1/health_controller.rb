# frozen_string_literal: true

module Api
  module V1
    class HealthController < ApplicationController
      skip_before_action :authenticate_user!

      def index
        render json: { status: "ok" }, status: :ok
      end

    end
  end
end
