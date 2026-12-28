# frozen_string_literal: true

module Service
  class AuthorizationError < Error
    def initialize(message = nil)
      super(message || I18n.t('errors.forbidden'), http_status: 403, error_type: :forbidden)
    end
  end
end
