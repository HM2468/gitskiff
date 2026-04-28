# frozen_string_literal: true

module Gitskiff
  module Middleware
    class RequestContext
      def initialize(app)
        @app = app
      end

      def call(env)
        # We should be using ActionDispatch::Request instead of
        # Rack::Request to be consistent with Rails, but due to a Rails
        # bug described in
        # hosts behind a load balancer will only see 127.0.0.1 for the
        # load balancer's IP.
        req = Rack::Request.new(env)

        Gitskiff::RequestContext.instance.client_ip = req.ip
        Gitskiff::RequestContext.instance.request_id = ActionDispatch::Request.new(env).uuid

        @app.call(env)
      end
    end
  end
end
