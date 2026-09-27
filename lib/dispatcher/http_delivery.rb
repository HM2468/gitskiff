# frozen_string_literal: true

module Dispatcher
  # Synchronous HTTP POST shared by the webhook and IM channels. Every attempt
  # is recorded in notify_logs; non-2xx responses and transport errors raise
  # HttpDeliveryError so DeliveryJob is retried with backoff.
  module HttpDelivery
    TIMEOUT       = 10
    BODY_LIMIT    = 5000
    SCHEMES       = %w[http https].freeze

    module_function

    # redact: header names whose values must not be written to notify_logs
    def post!(delivery, url:, body:, headers: {}, redact: [])
      raise SkipDelivery, 'missing url' if url.blank?
      raise SkipDelivery, "blocked url: #{url}" if blocked?(url)

      headers = { 'Content-Type' => 'application/json' }.merge(headers)
      result  = Gitskiff::HttpRequest.execute(method: :post, url:, payload: body, headers:, timeout: TIMEOUT)
      record!(delivery, result, headers, redact)

      return if result[:status] && (200..299).cover?(result[:response].code)

      raise HttpDeliveryError, "HTTP #{result[:response].code}: #{result[:response].body.to_s.first(200)}"
    end

    def blocked?(url)
      Gitskiff::UrlBlocker.blocked_url?(url, schemes: SCHEMES, allow_localhost: false, allow_local_network: false)
    end

    def record!(delivery, result, request_headers, redact = [])
      response = result[:response]
      success  = result[:status] && (200..299).cover?(response.code)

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
