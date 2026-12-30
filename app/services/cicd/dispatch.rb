# frozen_string_literal: true

module Cicd
  # Sends a main run's trigger webhook to its job's trigger URL
  # (docs/design/cicd_design.md 7.2) and logs every attempt in
  # cicd_integration_events (direction out). Signed GitHub style:
  # X-Gitskiff-Signature = sha256=hex(HMAC-SHA256(signing_secret, body)), so a
  # Generic Webhook Trigger whitelist can reject forgeries before a build is
  # queued. Failed attempts are retried with backoff; once retries run out
  # (or the URL is not allowed at all) the run and its checks end as error.
  class Dispatch
    RETRY_DELAYS = [ 30.seconds, 2.minutes, 10.minutes, 30.minutes, 1.hour ].freeze
    TIMEOUT = Dispatcher::HttpDelivery::TIMEOUT
    BODY_LIMIT = 2000
    USER_AGENT = 'Gitskiff-CI/1'
    # Failures before anything was sent, so another address may be tried
    CONNECT_ERRORS = [ Errno::ECONNREFUSED, Errno::EHOSTUNREACH, Errno::ENETUNREACH, Errno::EADDRNOTAVAIL ].freeze

    # status: the HTTP status, a negative Dispatcher::HttpDelivery code for
    # transport failures, or :blocked when the URL is not allowed
    Result = Data.define(:status, :error, :duration_ms) do
      def success? = status.is_a?(Integer) && status.between?(200, 299)
      def blocked? = status == :blocked
      def http_status
        status if status.is_a?(Integer) && status.positive?
      end
    end

    # manual: a redelivery from the integration page; its failure is only
    # logged (no retries, the run stays open)
    def self.call(main, attempt: 1, manual: false) = new(main.integration).deliver_run(main, attempt:, manual:)

    # A connectivity check from the integration page: no run, no retry
    def self.ping(integration) = new(integration).ping

    def initialize(integration)
      @integration = integration
    end

    def deliver_run(main, attempt:, manual: false)
      return if main.status == CheckLifecycle::COMPLETED || main.callback_token.nil?
      # A scheduled retry after a manual redelivery already got through
      return if attempt > 1 && !manual && main.dispatched_at

      job = main.integration_repo
      url = @integration.trigger_url(job)
      delivery_id = SecureRandom.uuid
      log = log!(delivery_id, TriggerPayload::EVENT, url, repo: main.repo, run_id: main.id, attempt:)
      body = TriggerPayload.new(main, delivery_id:).to_json
      result = post(url, body, TriggerPayload::EVENT, delivery_id)
      record!(log, result)
      main.dispatch = { 'status' => result.http_status, 'error' => result.error&.first(1024), 'at' => Time.current }.compact
      main.dispatched_at = Time.current if result.success?
      main.save!
      handle_failure(main, log, result, attempt) unless result.success? || manual
      result
    end

    # Goes where triggers go, a job's trigger URL (a pipeline builds nothing
    # for a ping): Jenkins refuses a POST to its root. Without an enabled job,
    # the base URL.
    def ping
      delivery_id = SecureRandom.uuid
      job = @integration.integration_repos.enabled.order(:id).first
      url = job ? @integration.trigger_url(job) : @integration.base_url.to_s
      log = log!(delivery_id, 'ping', url)
      body = JSON.generate('event' => 'ping', 'delivery_id' => delivery_id, 'sent_at' => Time.current.utc.iso8601,
                           'integration' => { 'id' => @integration.id, 'name' => @integration.name })
      post(url, body, 'ping', delivery_id).tap { |result| record!(log, result) }
    end

    private

    def handle_failure(main, log, result, attempt)
      delay = RETRY_DELAYS[attempt - 1] unless result.blocked?
      if delay
        log.update!(next_retry_at: delay.from_now)
        Cicd::DispatchJob.set(wait: delay).perform_later(main.id, attempt + 1)
      else
        RunTransitions.finish!(main, 'error', reason: result.blocked? ? 'dispatch_blocked' : 'dispatch_failed')
      end
    end

    def post(url, body, event, delivery_id)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      response = request(url, body, headers(body, event, delivery_id))
      Result.new(status: response.code, error: (response.body.to_s.first(BODY_LIMIT) unless response.success?),
                 duration_ms: elapsed_ms(started))
    rescue OutboundUrl::Blocked => e
      Result.new(status: :blocked, error: e.message, duration_ms: 0)
    rescue Gitskiff::HttpRequest::TimeoutError
      Result.new(status: Dispatcher::HttpDelivery::REQUEST_TIMEOUT, error: 'Request Timeout', duration_ms: elapsed_ms(started))
    rescue StandardError => e
      Result.new(status: Dispatcher::HttpDelivery::INTERNAL_ERROR, error: "#{e.class}: #{e.message}", duration_ms: elapsed_ms(started))
    end

    # "localhost" may resolve to ::1 first while the server listens on IPv4 only
    def request(url, body, headers)
      addresses = OutboundUrl.resolve!(url)
      begin
        Gitskiff::HttpRequest.request(:post, url, body:, headers:, timeout: TIMEOUT, ipaddr: addresses.shift)
      rescue *CONNECT_ERRORS
        retry if addresses.any?

        raise
      end
    end

    def headers(body, event, delivery_id)
      headers = { 'Content-Type' => 'application/json', 'User-Agent' => USER_AGENT, 'X-Gitskiff-Event' => event,
                  'X-Gitskiff-Delivery' => delivery_id, 'X-Gitskiff-Timestamp' => Time.current.to_i.to_s }
      signing_secret = @integration.secret_value(:config, :signing_secret)
      if signing_secret.present?
        headers['X-Gitskiff-Signature'] = Dispatcher::HmacSigner.header_value(signing_secret, WebHook::HMAC_DEFAULTS, body:)
      end
      auth_token = @integration.secret_value(:config, :auth_token_secret)
      headers['Authorization'] = "Bearer #{auth_token}" if auth_token.present?
      headers
    end

    # The body is not logged: it carries the callback token. The trigger path
    # query is dropped too (a Generic Webhook Trigger token selects the job).
    def log!(delivery_id, event, url, repo: nil, run_id: nil, attempt: 1)
      @integration.integration_events.create!(
        repo:, direction: 'out', delivery_id:, state: 'processing', attempts: attempt,
        request: { 'event' => event, 'run_id' => run_id, 'url' => url.to_s.split('?', 2).first }.compact
      )
    end

    def record!(log, result)
      log.update!(state: result.success? ? 'processed' : 'failed', processed_at: Time.current,
                  result: { 'status' => result.status.to_s, 'error' => result.error, 'duration_ms' => result.duration_ms }.compact)
    end

    def elapsed_ms(started) = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
  end
end
