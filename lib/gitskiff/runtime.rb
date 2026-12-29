# frozen_string_literal: true

module Gitskiff
  # Identifies which kind of server process the application runs in
  module Runtime
    class << self
      def puma?
        !!defined?(::Puma) && !defined?(ACTION_CABLE_SERVER)
      end

      def sidekiq?
        !!(defined?(::Sidekiq) && Sidekiq.server?)
      end

      def web_server?
        puma? || action_cable?
      end

      def action_cable?
        !!defined?(ACTION_CABLE_SERVER)
      end
    end
  end
end
