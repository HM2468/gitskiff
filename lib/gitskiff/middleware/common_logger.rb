# frozen_string_literal: true

module Gitskiff
  module Middleware
    class CommonLogger
      CONTROLLER_KEY = 'action_controller.instance'
      ENDPOINT_KEY = 'api.endpoint'
      ALLOWED_SUFFIXES = Set.new(%w[json js atom rss xml zip])

      GITSKIFF_USER = 'gitskiff.user'
      GITSKIFF_NAMESPACE = 'gitskiff.namespace'
      GITSKIFF_PATH_WITH_NAMESPACE = 'gitskiff.path_with_namespace'

      def initialize(app, logger = nil)
        @app = app
        @logger = logger
      end

      def call(env)
        start_time = Time.now
        status, header, body = @app.call(env)
        body = ::Rack::BodyProxy.new(body) { log(env, status, header, start_time) }
        [ status, header, body ]
      end

      private

      def log(env, status, header, start_time)
        return unless @logger

        finish_time = Time.now
        info = {
          gitskiff_user: env[GITSKIFF_USER] || '',
          gitskiff_namespace: env[GITSKIFF_NAMESPACE] || '',
          gitskiff_path_with_namespace: env[GITSKIFF_PATH_WITH_NAMESPACE] || '',
          time: finish_time.iso8601,
          start_time: start_time.iso8601,
          time_s: finish_time - start_time,
          request_method: env['REQUEST_METHOD'],
          http_version: env['HTTP_VERSION'],
          status: status.to_i,
          path_info: env['PATH_INFO'].to_s,
          query_string: env['QUERY_STRING'].to_s,
          remote_addr: env['HTTP_X_FORWARDED_FOR'] || env['REMOTE_ADDR'] || '',
          request_id: env['action_dispatch.request_id'].to_s
        }
        info.merge!(controller_and_action(env))
        @logger << "#{info.to_json}\n"
      end

      def controller_and_action(env)
        if env[CONTROLLER_KEY]
          from_controller(env)
        elsif env[ENDPOINT_KEY]
          from_endpoint(env)
        else
          { controller: '', action: '' }
        end
      end

      def from_controller(env)
        controller = env[CONTROLLER_KEY]

        action = "#{controller.action_name}"

        # Devise exposes a method called "request_format" that does the below.
        # However, this method is not available to all controllers (e.g. certain
        # Doorkeeper controllers). As such we use the underlying code directly.
        suffix = controller.request.format.try(:ref).to_s

        # Sometimes the request format is set to silly data such as
        # "application/xrds+xml" or actual URLs. To prevent such values from
        # increasing the cardinality of our metrics, we limit the number of
        # possible suffixes.
        if suffix && ALLOWED_SUFFIXES.include?(suffix)
          action = "#{action}.#{suffix}"
        end

        { controller: controller.class.name, action: }
      end

      def from_endpoint(env)
        endpoint = env[ENDPOINT_KEY]

        begin
          route = endpoint.route
        rescue
          # endpoint.route is calling env[Grape::Env::GRAPE_ROUTING_ARGS][:route_info]
          # but env[Grape::Env::GRAPE_ROUTING_ARGS] is nil in the case of a 405 response
          # so we're rescuing exceptions and bailing out
        end

        if route
          { controller: 'Grape', action: '' }
        else
          { controller: '', action: '' }
        end
      end
    end
  end
end
