# frozen_string_literal: true

module Gitskiff
  module Middleware
    class RequestContext
      def initialize(app)
        @app = app
      end

      def call(env)
        Gitskiff::RequestContext.instance.request_id = ActionDispatch::Request.new(env).uuid

        @app.call(env)
      end
    end
  end
end
