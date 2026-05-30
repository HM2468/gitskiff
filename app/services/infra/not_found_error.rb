# frozen_string_literal: true

module Service
  class NotFoundError < Error
    def initialize(message = nil)
      super(message || I18n.t('errors.not_found'), http_status: 404, error_type: :not_found)
    end
  end
end
