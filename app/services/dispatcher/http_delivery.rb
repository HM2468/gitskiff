# frozen_string_literal: true

module Dispatcher
  # Synchronous HTTP POST shared by the webhook and IM channels. Every attempt
  # is recorded in notify_logs; non-2xx responses and transport errors raise
  # HttpDeliveryError so DeliveryJob is retried with backoff.
  module HttpDelivery
    TIMEOUT       = 10
    BODY_LIMIT    = 5000
    SCHEMES       = %w[http https].freeze

    INTERNAL_ERROR  = -1
    REQUEST_TIMEOUT = -2

    module_function

    # redact: header names whose values must not be written to notify_logs
    def post!(delivery, url:, body:, headers: {}, redact: [])
      raise SkipDelivery, 'missing url' if url.blank?
      raise SkipDelivery, "blocked url: #{url}" if blocked?(url)

      headers  = { 'Content-Type' => 'application/json' }.merge(headers)
      response = deliver(url, body, headers)
      record!(delivery, response, headers, redact)

      return if response.success?

      raise HttpDeliveryError, "HTTP #{response.code}: #{response.body.to_s.first(200)}"
    end

    # Transport failures become a response with a negative code so they are
    # logged like any other failed attempt
    def deliver(url, body, headers)
      Gitskiff::HttpRequest.request(:post, url, body:, headers:, timeout: TIMEOUT)
    rescue Gitskiff::HttpRequest::TimeoutError
      Gitskiff::HttpRequest::Response.new(code: REQUEST_TIMEOUT, body: 'Request Timeout', headers: {})
    rescue StandardError => e
      Gitskiff::AppLogger.info "#{name}.deliver(POST #{url}) raise #{e.class}: #{e.message}"
      Gitskiff::HttpRequest::Response.new(code: INTERNAL_ERROR, body: e.message.presence || 'Internal Error', headers: {})
    end

    def blocked?(url)
      Gitskiff::UrlBlocker.blocked_url?(url, schemes: SCHEMES, allow_localhost: false, allow_local_network: false)
    end

    def record!(delivery, response, request_headers, redact = [])
      success = response.success?

      NotifyLog.create!(
        notify_delivery_id: delivery.id,
        status:             success ? :success : :failed,
        http_status:        response.code.to_i.positive? ? response.code : nil,
        response_body:      response.body.to_s.first(BODY_LIMIT),
        error_message:      (response.body.to_s.first(BODY_LIMIT) unless success),
        request_headers:    request_headers.to_h { |k, v| [ k, redact.include?(k) ? '[FILTERED]' : v ] },
        response_headers:   response.headers.to_h
      )
    end
  end
end
