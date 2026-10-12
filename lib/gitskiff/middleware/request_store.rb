# frozen_string_literal: true

module Gitskiff
  module Middleware
    # Opens Gitskiff::SafeRequestStore for the request. The store is closed
    # once the body has been fully served, so streamed bodies still see it.
    class RequestStore
      def initialize(app)
        @app = app
      end

      def call(env)
        Gitskiff::SafeRequestStore.begin!

        status, headers, body = @app.call(env)
        body = Rack::BodyProxy.new(body) { close_store }
        returned = true

        [ status, headers, body ]
      ensure
        close_store unless returned
      end

      private

      def close_store
        Gitskiff::SafeRequestStore.end!
        Gitskiff::SafeRequestStore.clear!
      end
    end
  end
end
