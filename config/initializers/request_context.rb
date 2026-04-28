# frozen_string_literal: true

Gitskiff::Application.configure do |config|
  config.middleware.insert_after RequestStore::Middleware, Gitskiff::Middleware::RequestContext
end
