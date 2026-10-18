# frozen_string_literal: true

require 'socket'

# Stand-in for the Rails internal API, used by the integration suites — see
# docs/integration_test_plan.md §2.
#
# gitaly runs pre/post-receive hooks on EVERY ref update (branch creation,
# tags, UserCommitFiles commits) and those hooks POST to the Rails internal
# API (/api/internal/allowed, /pre_receive, /post_receive). Pointing
# GITSKIFF_RAILS_URL at a dead port fails every git write, and serving the
# real Rails app is not an option either: the hook handler would answer on
# another thread with its own DB connection and could not see the caller's
# uncommitted test-transaction rows.
#
# The stub therefore answers the three hook endpoints with the same JSON
# shapes as Api::Internal::GitalyController and allows every ref change.
# Permission behaviour is asserted through the Rails-side services; the hook
# layer is out of scope for the suites.
#
# Two modes:
#   * a process: bin/integration-internal-api-stub (the Procfile.test entry)
#   * a background thread inside the rake process (lib/tasks/integration.rake),
#     for bare `bin/rails api:integration` runs without Procfile.test
module IntegrationTests
  module InternalApiStub
    DEFAULT_PORT = ENV.fetch('GITALY_INTERNAL_API_STUB_PORT', '9999').to_i

    RESPONSES = {
      # gitaly's own gitlab client (internal/gitlab)
      '/api/internal/allowed'      => '{"status":true}',
      '/api/internal/pre_receive'  => '{"reference_counter_increased":true}',
      '/api/internal/post_receive' => '{"reference_counter_decreased":true,"messages":[]}',
      # git-hook custom hooks (golang/git-hook): result 0 = allowed, empty
      # rules = nothing enforced. file_limitsize mirrors the Rails default
      # single-file quota (RepoSizeStats#single_file_limit, in MB) — 0 would
      # read as "no file may exceed 0 bytes" and reject every push.
      '/api/internal/authorize/hook'     => '{"result":0,"message":"","file_limitsize":100,"uflimit":0}',
      '/api/internal/authorize/hkupdate' => '{"result":0,"message":""}'
    }.freeze

    module_function

    def port_open?(port = DEFAULT_PORT)
      TCPSocket.new('127.0.0.1', port).close
      true
    rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
      false
    end

    # Serves forever on the calling thread (process mode).
    def run!(port = DEFAULT_PORT)
      server = TCPServer.new('127.0.0.1', port)
      warn "internal API stub listening on http://127.0.0.1:#{port}"
      loop do
        Thread.start(server.accept) { |sock| handle(sock) }
      end
    end

    # Serves on a background thread and returns immediately (rake mode).
    def start_background!(port = DEFAULT_PORT)
      Thread.new { run!(port) }
    end

    def handle(sock)
      request = sock.gets.to_s
      headers = {}
      while (line = sock.gets.to_s) && line != "\r\n"
        name, value = line.split(':', 2)
        headers[name.to_s.strip.downcase] = value.to_s.strip if value
      end
      sock.read(headers['content-length'].to_i) if headers['content-length']
      body = RESPONSES.fetch(request.split(' ')[1].to_s, '{}')
      sock.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{body.bytesize}\r\nConnection: close\r\n\r\n#{body}")
    rescue StandardError
      nil # a stub never raises into the caller
    ensure
      begin
        sock.close
      rescue StandardError
        nil
      end
    end
  end
end
