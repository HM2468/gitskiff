# frozen_string_literal: true

module Service
  class BusinessError < Error
    def initialize(message = nil)
      super(message, http_status: 422, error_type: :business_rule)
    end
  end
end
