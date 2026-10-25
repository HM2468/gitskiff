# frozen_string_literal: true

require 'uri'

module Cicd
  class HttpUrl
    def self.safe(value)
      uri = URI.parse(value.to_s)
      return unless uri.is_a?(URI::HTTP) && uri.host.present?
      return if uri.userinfo || uri.query || uri.fragment || value.to_s.match?(/[[:cntrl:]]/)

      uri.to_s
    rescue URI::InvalidURIError
      nil
    end
  end
end
