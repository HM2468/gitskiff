# encoding: utf-8

require 'rest-client'
require 'singleton'

class Gitskiff::HttpRequest
  include Singleton

  SCHEMES = %w[http https]
  USER_AGENT = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/62.0.3202.89 Safari/537.36'.freeze

  class << self
    delegate :execute, :execute_with_duration, :execute_with_user_agent, to: :instance

    def delete(url, headers: {}, timeout: 10)
      RestClient::Request.execute(method: :delete, url:, headers:, timeout:, verify_ssl: OpenSSL::SSL::VERIFY_NONE)
    end

    def get(url, headers: {}, timeout: 10)
      RestClient::Request.execute(method: :get, url:, headers:, timeout:, verify_ssl: OpenSSL::SSL::VERIFY_NONE)
    end

    def patch(url, payload, headers: {}, timeout: 10)
      RestClient::Request.execute(method: :patch, url:, payload:, headers:, timeout:, verify_ssl: OpenSSL::SSL::VERIFY_NONE)
    end

    def post(url, payload, headers: {}, timeout: 10)
      RestClient::Request.execute(method: :post, url:, payload:, headers:, timeout:, verify_ssl: OpenSSL::SSL::VERIFY_NONE)
    end

    def put(url, payload, headers: {}, timeout: 10)
      RestClient::Request.execute(method: :put, url:, payload:, headers:, timeout:, verify_ssl: OpenSSL::SSL::VERIFY_NONE)
    end

    def format_url(url, username, password)
      return url if username.blank? || password.blank?

      uri = Addressable::URI.parse(url)
      return url unless SCHEMES.include?(uri.scheme)

      uri.user = username
      uri.password = password
      uri.normalize.to_s
    end
  end

  class InternalResponse
    attr_reader :headers, :body, :code

    INTERNAL_ERROR  = -1
    REQUEST_TIMEOUT = -2

    def initialize(options = {})
      @headers = options.fetch(:headers, {})
      @body    = options.fetch(:body, 'Internal Error')
      @code    = options.fetch(:code, INTERNAL_ERROR)
    end

    def self.build(type = nil, message: nil)
      if :request_timeout == type
        self.new(code: REQUEST_TIMEOUT, body: 'Request Timeout')
      else
        self.new(body: message.presence || 'Internal Error')
      end
    end

    def to_s
      @body
    end
  end

  def execute(options = {})
    response = RestClient::Request.execute({ timeout: 10, verify_ssl: OpenSSL::SSL::VERIFY_NONE }.deep_merge(options))
    { status: true, response:, request_args: options }
  rescue RestClient::RequestTimeout => e
    { status: false, response: InternalResponse.build(:request_timeout), request_args: options }
  rescue RestClient::ExceptionWithResponse => e
    { status: false, response: e.response, request_args: options }
  rescue => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}(#{options[:method]} #{options[:url]}) raise #{e}"
    { status: false, response: InternalResponse.build(message: e.message), request_args: options }
  end

  def execute_with_duration(options = {})
    start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    execute(options).merge(duration: Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time)
  end

  def execute_with_user_agent(options = {})
    execute({ headers: { user_agent: USER_AGENT } }.deep_merge(options))
  end
end
