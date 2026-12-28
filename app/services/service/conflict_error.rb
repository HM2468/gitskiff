# frozen_string_literal: true

module Service
  class ConflictError < Error
    def initialize(message = nil)
      super(message, http_status: 409, error_type: :conflict)
    end
  end
end
