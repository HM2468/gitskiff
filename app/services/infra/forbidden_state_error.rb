# frozen_string_literal: true

module Service
  class ForbiddenStateError < Error
    def initialize(message = nil)
      super(message, http_status: 422, error_type: :forbidden_state)
    end
  end
end
