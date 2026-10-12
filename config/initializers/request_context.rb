# frozen_string_literal: true

Gitskiff::Application.configure do |config|
  config.middleware.insert_after ActionDispatch::RequestId, Gitskiff::Middleware::RequestStore
  config.middleware.insert_after Gitskiff::Middleware::RequestStore, Gitskiff::Middleware::RequestContext
end

# Code reloading in development drops the per-request state
ActiveSupport::Reloader.to_complete { Gitskiff::SafeRequestStore.clear! }
