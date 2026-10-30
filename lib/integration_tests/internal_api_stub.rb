# frozen_string_literal: true

require 'socket'

# Stand-in for the Rails internal API, used by the integration suites — see
# docs/integration_test_plan.md §2.
#
# gitaly runs pre/post-receive hooks on EVERY ref update (branch creation,
# tags, UserCommitFiles commits) and those hooks POST to the Rails internal
# API (/api/v1/internal/allowed, /pre_receive, /post_receive). Pointing
# GITSKIFF_RAILS_URL at a dead port fails every git write, and the test
# process cannot serve them while one of its own service calls is waiting
# on that very gitaly write.
#
# The stub therefore answers the hook endpoints itself — same JSON shapes as
# Api::V1::Internal::GitalyController / AuthorizeController, every ref change
# allowed — for gitaly writes issued by the Rails services (protocol "web"):
# their permission behaviour is asserted through the Rails-side services.
#
# Real pushes (git clients through the integration http-gate) are different:
# the test process is blocked in `git push`, not in a gitaly RPC, so the
# hook checks of those pushes are forwarded verbatim (path, signature
# headers, body) to the real Rails app the git-client cases serve in-process
# (IntegrationTests::RailsServer on RAILS_PORT). Branch protection and the
# other push rules are then enforced exactly like in production. When that
# server is not up the stub falls back to its canned answers.
#
# Runs as the `internal-api-stub` process of Procfile.test
# (bin/integration-internal-api-stub); see that manifest for how the gitaly
# and its hooks tree are pointed at it.
require 'json'
require 'net/http'

module IntegrationTests
  module InternalApiStub
    DEFAULT_PORT = ENV.fetch('GITALY_INTERNAL_API_STUB_PORT', '9999').to_i
    # The in-process Rails server of the git-client cases
    RAILS_PORT = ENV.fetch('INTEGRATION_RAILS_PORT', '9997').to_i

    # Headers the internal-API signature (InternalSignature) is computed from
    # or the controllers read; everything else is hop-local.
    FORWARDED_HEADERS = %w[content-type user-agent x-forwarded-for].freeze
    SIGNATURE_HEADER_PREFIX = 'x-internal-'

    RESPONSES = {
      # gitaly's own gitlab client (internal/gitlab)
      '/api/v1/internal/allowed'      => '{"status":true}',
      '/api/v1/internal/pre_receive'  => '{"reference_counter_increased":true}',
      '/api/v1/internal/post_receive' => '{"reference_counter_decreased":true,"messages":[]}',
      # git-hook custom hooks (golang/git-hook): result 0 = allowed, empty
      # rules = nothing enforced. file_limitsize mirrors the Rails default
      # single-file quota (RepoSizeStats#single_file_limit, in MB) — 0 would
      # read as "no file may exceed 0 bytes" and reject every push.
      '/api/v1/internal/authorize/hook'     => '{"result":0,"message":"","file_limitsize":100,"uflimit":0}',
      '/api/v1/internal/authorize/hkupdate' => '{"result":0,"message":""}'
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

    # Hook checks of a git-client push: gitaly's /allowed carries the
    # transport ("web" for service writes), git-hook's pre-receive check an
    # app_session only the gates set.
    def real_push?(path, body)
      payload = JSON.parse(body.to_s)
      case path
      when '/api/v1/internal/allowed'        then payload['protocol'].to_s != 'web'
      when '/api/v1/internal/authorize/hook', '/api/v1/internal/authorize/hkupdate'
        payload['app_session'].to_s != ''
      else false
      end
    rescue JSON::ParserError
      false
    end

    # [status, body] from the in-process Rails server, nil when it is not up
    def forward(path, headers, body)
      request = Net::HTTP::Post.new(path)
      headers.each do |name, value|
        request[name] = value if FORWARDED_HEADERS.include?(name) || name.start_with?(SIGNATURE_HEADER_PREFIX)
      end
      request.body = body
      response = Net::HTTP.start('127.0.0.1', RAILS_PORT, open_timeout: 1, read_timeout: 60) { |http| http.request(request) }
      [response.code.to_i, response.body.to_s]
    rescue SystemCallError, IOError, Net::OpenTimeout
      nil
    end

    def handle(sock)
      request = sock.gets.to_s
      headers = {}
      while (line = sock.gets.to_s) && line != "\r\n"
        name, value = line.split(':', 2)
        headers[name.to_s.strip.downcase] = value.to_s.strip if value
      end
      body = headers['content-length'] ? sock.read(headers['content-length'].to_i) : ''
      path = request.split(' ')[1].to_s
      status, answer = (forward(path, headers, body) if real_push?(path, body)) || [200, RESPONSES.fetch(path, '{}')]
      sock.write("HTTP/1.1 #{status} OK\r\nContent-Type: application/json\r\nContent-Length: #{answer.bytesize}\r\nConnection: close\r\n\r\n#{answer}")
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
