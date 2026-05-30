# frozen_string_literal: true

module Service
  class ValidationError < Error
    def initialize(message = nil)
      super(message, http_status: 422, error_type: :validation)
    end
  end
end
