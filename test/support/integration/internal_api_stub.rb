# frozen_string_literal: true

# Stand-in for the Rails internal API, used by the integration suites — see
# docs/testing/integration_test_plan.md §2.
#
# gitaly runs pre/post-receive hooks on EVERY ref update (branch creation,
# tags, UserCommitFiles commits) and those hooks POST to the Rails internal
# API (/api/v1/internal/allowed, /pre_receive, /post_receive). Pointing
# GITSKIFF_RAILS_URL at a dead port fails every git write, and the test
# process cannot serve them while one of its own service calls is waiting
# on that very gitaly write.
#
# When the in-process Rails server is running, forward all Gitaly allowed
# and post_receive calls, including web writes: Rails owns push receipts.
# Isolated service tests without that server retain canned hook replies;
# they do not exercise the push-event lifecycle. Real lifecycle tests must
# start RailsServer before issuing writes.
#
# Runs as the `internal-api-stub` process of Procfile.test
# (bin/integration-internal-api-stub); see that manifest for how the gitaly
# and its hooks tree are pointed at it.
require 'json'
require 'net/http'
require 'socket'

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
      # Custom hooks retain authorization / readonly policy only. File-size
      # and commit rules are checked by Rails /allowed for real pushes.
      '/api/v1/internal/authorize/hook'     => '{"result":0,"message":""}',
      '/api/v1/internal/authorize/hkupdate' => '{"result":0,"message":""}'
    }.freeze

    ALLOWED_PATH = '/api/v1/internal/allowed'
    POST_RECEIVE_PATH = '/api/v1/internal/post_receive'

    # Pushes whose /allowed got the canned reply because the Rails server
    # was not up yet. Their /post_receive stays canned too: forwarded alone,
    # it would reach Rails without the pre-receive snapshot /allowed records
    # and fail the write.
    CANNED_PUSHES = Set.new
    CANNED_LOCK = Mutex.new

    module_function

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
      when ALLOWED_PATH, POST_RECEIVE_PATH then true
      when '/api/v1/internal/authorize/hook', '/api/v1/internal/authorize/hkupdate'
        payload['app_session'].to_s != ''
      else false
      end
    rescue JSON::ParserError
      false
    end

    def push_id_of(body)
      payload = JSON.parse(body.to_s)
      id = payload['push_id'] if payload.is_a?(Hash)
      id unless id.to_s.empty?
    rescue JSON::ParserError
      nil
    end

    # [status, body] from the in-process Rails server, nil when it is not up
    def forward(path, headers, body)
      request = Net::HTTP::Post.new(path)
      headers.each do |name, value|
        request[name] = value if FORWARDED_HEADERS.include?(name) || name.start_with?(SIGNATURE_HEADER_PREFIX)
      end
      request.body = body
      response = Net::HTTP.start('127.0.0.1', RAILS_PORT, open_timeout: 1, read_timeout: 60) { |http| http.request(request) }
      [ response.code.to_i, response.body.to_s ]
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
      push_id = push_id_of(body)
      canned = path == POST_RECEIVE_PATH && CANNED_LOCK.synchronize { CANNED_PUSHES.delete?(push_id) }
      reply = forward(path, headers, body) if !canned && real_push?(path, body)
      CANNED_LOCK.synchronize { CANNED_PUSHES << push_id } if reply.nil? && path == ALLOWED_PATH && push_id
      status, answer = reply || [ 200, RESPONSES.fetch(path, '{}') ]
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
