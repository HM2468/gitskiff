# frozen_string_literal: true

require 'net/http'

# Small HTTP client on Net::HTTP. TLS certificates are always verified and
# redirects are never followed: callers decide what a 3xx means.
#
#   res = Gitskiff::HttpRequest.request(:get, url, headers: {}, timeout: 10)
#   res.code    # => 200
#   res.headers # => { 'content-type' => 'application/json', ... }
#
# ipaddr: connect to this address instead of resolving the host again (the
# Host header and TLS verification still use the URL's host), so a caller
# that vetted the resolved address is not bypassed by DNS rebinding.
#
# Timeouts raise TimeoutError; other transport failures (SocketError,
# OpenSSL::SSL::SSLError, Errno::*) propagate unchanged.
class Gitskiff::HttpRequest
  SCHEMES = %w[http https].freeze
  TIMEOUT_ERRORS = [ Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout ].freeze

  class TimeoutError < StandardError; end

  Response = Struct.new(:code, :body, :headers, keyword_init: true) do
    def success? = (200..299).cover?(code)
    def redirect? = (300..399).cover?(code)
    def to_s = body.to_s
  end

  class << self
    def request(method, url, body: nil, headers: {}, timeout: 10, user: nil, password: nil, ipaddr: nil)
      uri = URI(url)
      raise ArgumentError, "unsupported scheme: #{uri.scheme.inspect}" unless SCHEMES.include?(uri.scheme)

      req = Net::HTTP.const_get(method.to_s.capitalize).new(uri)
      headers.each { |k, v| req[k.to_s] = v.to_s }
      req.basic_auth(user, password.to_s) if user.present?
      req.body = body unless body.nil?

      http = Net::HTTP.new(uri.hostname, uri.port)
      http.ipaddr = ipaddr if ipaddr
      http.use_ssl = uri.scheme == 'https'
      http.open_timeout = http.read_timeout = http.write_timeout = timeout
      res = http.start { http.request(req) }
      Response.new(code: res.code.to_i, body: res.body.to_s, headers: res.each_header.to_h)
    rescue *TIMEOUT_ERRORS => e
      raise TimeoutError, e.message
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
end
