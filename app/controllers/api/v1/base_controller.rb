# frozen_string_literal: true

# app/controllers/api/v1/base_controller.rb
module Api
  module V1
    class BaseController < ApplicationController
      skip_before_action :verify_authenticity_token
      skip_before_action :authenticate_user!
      before_action :authenticate_service
      around_action :log_api_request

      private

      def authenticate_service
        api_key = request.headers["X-Api-Key"]

        if api_key.blank?
          render json: { error: "API key missing" }, status: :unauthorized
          return
        end

        # Only a digest of the key is stored (see Service::Key).
        key = Service::Key.find_by_api_key(api_key) # rubocop:disable Rails/DynamicFindBy -- a real method that digests the key

        # Store the key for logging purposes
        @current_key_for_logging = key

        # Create initial usage record for detailed logging
        if key
          @usage_record = key.usages.create(
            request_path: request.path,
            request_method: request.method,
            ip_address: request.remote_ip,
            response_code: key.may_use? && key.service.active? ? 200 : 401,
            user_agent: request.user_agent,
            requested_at: Time.current
          )

          # Log deprecated keys
          Rails.logger.warn("Deprecated key used: Service #{key.service.name}, Key ID #{key.id}") if key.deprecated?

          # Log revoked keys
          Rails.logger.warn("Revoked key attempted: Service #{key.service.name}, Key ID #{key.id}") if key.revoked?
        end

        @current_service = key&.may_use? ? key.service : nil
        @current_service = nil unless @current_service&.active?
        @current_key = key if @current_service

        return if @current_service

        render json: { error: "Invalid API key" }, status: :unauthorized
      end

      def current_service
        @current_service
      end

      def current_key
        @current_key
      end

      def log_api_request
        start_time = Time.current

        yield

        duration_ms = ((Time.current - start_time) * 1000).round

        # Update the usage record with comprehensive logging data
        if @usage_record
          update_usage_record_with_details(duration_ms)
        end
      rescue => e
        # Log error details and ensure usage record is updated even on errors
        Rails.logger.error("API request error: #{e.message}")
        @usage_record&.update(
          response_code: 500,
          duration_ms: ((Time.current - start_time) * 1000).round,
          response_body: { error: "Internal server error", message: e.message }.to_json
        )
        raise
      end

      def update_usage_record_with_details(duration_ms)
        return unless @usage_record

        # Filter sensitive data from headers and params
        filtered_headers = filter_sensitive_headers(request_http_headers)
        filtered_params = filter_sensitive_params(request.params)
        filtered_response_headers = filter_sensitive_headers(response.headers.to_h) if response

        # Get request body (for POST/PUT/PATCH requests)
        request_body = nil
        if log_bodies? && %w[POST PUT PATCH].include?(request.method) && request.raw_post.present?
          begin
            request_body = filter_sensitive_params(JSON.parse(request.raw_post)).to_json
          rescue JSON::ParserError
            request_body = "[Non-JSON request body]"
          end
        end

        # Get response body if it's JSON
        response_body = nil
        if log_bodies? && response && response.body.present?
          begin
            parsed_response = JSON.parse(response.body)
            response_body = filter_sensitive_params(parsed_response).to_json
          rescue JSON::ParserError
            response_body = "[Non-JSON response body]"
          end
        end

        # Update the usage record
        @usage_record.update(
          response_code: response&.status || 500,
          duration_ms: duration_ms,
          request_headers: filtered_headers.to_json,
          request_body: request_body,
          response_headers: filtered_response_headers&.to_json,
          response_body: response_body,
          user_id: filtered_params["user_id"]
        )
      rescue => e
        Rails.logger.error("Failed to update usage record: #{e.message}")
      end

      # Whether the usage row keeps the request and response bodies. An
      # endpoint whose bodies hold internal staff-only data turns it off.
      def log_bodies? = true

      # The HTTP headers of the request, by their Rack names (HTTP_ACCEPT).
      # request.headers.to_h is the whole Rack env: it also holds the app's
      # own objects and keys (action_dispatch.secret_key_base among them),
      # which must never be stored. A value that is not valid UTF-8 would
      # make the JSON fail, and the row would lose every other field.
      HEADER_KEYS = /\A(?:HTTP_|CONTENT_TYPE\z|CONTENT_LENGTH\z)/

      # A proxy or a client can send a credential in a header that is not in
      # the list below (Proxy-Authorization, Cf-Access-Jwt-Assertion,
      # X-Auth-Token), so a name with one of these words is dropped too.
      CREDENTIAL_HEADER = /auth|secret|token|key|jwt|cookie|session|signature|password|credential/

      def request_http_headers
        request.headers.env.select { |key, _| key.is_a?(String) && key.match?(HEADER_KEYS) }
               .transform_values { |value| value.to_s.dup.force_encoding(Encoding::UTF_8).scrub }
      end

      def filter_sensitive_headers(headers)
        # Remove sensitive headers.
        #
        # request.headers.to_h yields raw Rack env keys (e.g. "HTTP_AUTHORIZATION",
        # "HTTP_X_API_KEY", "HTTP_COOKIE"), so a naive `key.downcase` comparison
        # against "authorization" etc. never matches and the secrets are persisted
        # verbatim. Normalize each key (strip leading HTTP_, downcase, "_" -> "-")
        # before matching so sensitive headers are actually redacted.
        sensitive_headers = %w[
          authorization x-api-key cookie set-cookie
          x-csrf-token x-forwarded-for x-real-ip
        ]

        headers.reject do |key, _|
          name = normalize_header_name(key)
          sensitive_headers.include?(name) || name.match?(CREDENTIAL_HEADER)
        end
      end

      def normalize_header_name(key)
        key.to_s.sub(/\AHTTP_/, "").tr("_", "-").downcase
      end

      def filter_sensitive_params(params)
        # Use Rails' built-in parameter filtering
        filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
        filter.filter(params)
      end

    end
  end
end
