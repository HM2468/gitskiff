# frozen_string_literal: true

module Api
  # The error body of every API version and of the machine API v1 hooks:
  #   { "error": { "code": "not_found", "message": "...", "details": {} } }
  # Methods only; each base controller registers its own rescue_from.
  module ErrorRendering
    extend ActiveSupport::Concern

    ERROR_CODES = {
      400 => 'bad_request', 401 => 'unauthorized', 403 => 'forbidden', 404 => 'not_found',
      409 => 'conflict', 413 => 'content_too_large', 422 => 'validation_failed', 429 => 'rate_limited'
    }.freeze

    private

    def render_api_error(code:, status:, message:, details: {})
      render json: { error: { code:, message:, details: } }, status:
    end

    def not_found(_exception = nil)
      render_api_error(code: 'not_found', status: :not_found, message: 'Resource not found')
    end

    def forbidden(_exception = nil)
      render_api_error(code: 'forbidden', status: :forbidden, message: 'You do not have permission to perform this action')
    end

    def validation_failed(message, details = {})
      render_api_error(code: 'validation_failed', status: :unprocessable_entity, message:, details:)
    end

    def render_error(message, status)
      render_api_error(code: ERROR_CODES.fetch(Rack::Utils.status_code(status), 'error'), status:, message:)
    end

    def parameter_missing(exception)
      validation_failed(exception.message, { exception.param => [ 'is missing' ] })
    end

    # Never echoes the exception text; development keeps the Rails error page
    def internal_error(exception)
      raise exception if Rails.application.config.consider_all_requests_local

      Rails.logger.error("#{exception.class}: #{exception.message}\n#{Array(exception.backtrace).first(20).join("\n")}")
      render_api_error(code: 'internal_error', status: :internal_server_error, message: 'Internal server error')
    end
  end
end
