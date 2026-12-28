# frozen_string_literal: true

module Service
  # Minimal base class for all service objects.
  #
  # Provides:
  #   - current_user / params readers
  #   - Pundit can? via PunditCan
  #   - URL helpers
  #   - self.call class-level entry point
  #   - protected success/error shorthand builders
  #   - protected authorize! guard
  class Base
    include Gitskiff::Routes.url_helpers
    include PunditCan
    include PageSizes

    attr_reader :current_user, :params

    # Class-level convenience entry point. Delegates to new(...).call.
    # Subclasses override #call, not this method.
    def self.call(*args, **kwargs, &block)
      new(*args, **kwargs, &block).call
    end

    # Subclasses must implement #call and return a ServiceResponse.
    def call
      raise NotImplementedError, "#{self.class}#call is not implemented"
    end

    protected

    # Raise Service::AuthorizationError unless current_user satisfies the Pundit check.
    def authorize!(action, subject)
      raise Service::AuthorizationError unless can?(current_user, action, subject)
    end

    # Build a success ServiceResponse.
    def success(payload: {}, message: nil)
      ServiceResponse.success(payload:, message:)
    end

    # Build an error ServiceResponse.
    def error(message, http_status: 422, error_type: nil)
      ServiceResponse.error(message:, http_status:, error_type:)
    end
  end
end
