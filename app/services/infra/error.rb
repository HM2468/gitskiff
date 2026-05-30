# frozen_string_literal: true

module Service
  # Base for all expected service errors.
  # Subclasses are caught by ServiceResponse.wrap and converted to error responses.
  # Plain StandardError subclasses bubble up as unhandled 500s.
  class Error < StandardError
    attr_reader :http_status, :error_type

    def initialize(message = nil, http_status: 422, error_type: :service_error)
      super(message)
      @http_status = http_status
      @error_type  = error_type
    end
  end
end
