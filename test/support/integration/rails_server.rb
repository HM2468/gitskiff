# frozen_string_literal: true

require 'puma'

# The real Rails app served from inside the test process, for the
# integration http-gate (Procfile.test) — see docs/testing/integration_test_plan.md §4.
#
# The gate authorizes every git request against /api/v1/internal/authorize/*,
# and the internal-API stub forwards the hook checks of real pushes here
# (test/support/integration/internal_api_stub.rb). Serving them from a thread of
# the test process means the production code paths answer (PAT auth, repo
# permissions, branch protection) against the very rows the cases wrote:
# cases are non-transactional, so another connection sees them. While a
# `git` command runs, the test thread only waits on the child process, so
# the server threads never race a case for its own request.
#
# Started on first use (IntegrationTests::GitClient) and kept up until the
# process exits.
module IntegrationTests
  module RailsServer
    PORT = ENV.fetch('INTEGRATION_RAILS_PORT', '9997').to_i
    LOCK = Mutex.new
    SERVED = 'gitskiff.integration.rails_server'

    # In Warden test mode, sign_in queues a block for the next request the
    # process serves. This server answers the gates and the internal-API
    # stub — hooks of other lanes' web writes included — at any moment, so
    # its requests count as asset requests, which leave that queue to the
    # case's own integration session.
    module KeepTestSignIns
      def asset_request? = env[SERVED] || super
    end
    Warden::Proxy.prepend(KeepTestSignIns)

    APP = lambda do |env|
      env[SERVED] = true
      Rails.application.call(env)
    end

    module_function

    def ensure_running!
      LOCK.synchronize do
        return if @server

        server = Puma::Server.new(APP, nil, min_threads: 0, max_threads: 4, log_writer: Puma::LogWriter.null)
        server.add_tcp_listener('127.0.0.1', PORT)
        server.run
        @server = server
      end
    end
  end
end
