# frozen_string_literal: true

require 'uri'

module Cicd
  class HttpUrl
    # Endpoints (integration base URLs): no credentials, query or fragment
    def self.safe(value)
      uri = URI.parse(value.to_s)
      return unless uri.is_a?(URI::HTTP) && uri.host.present?
      return if uri.userinfo || uri.query || uri.fragment || value.to_s.match?(/[[:cntrl:]]/)

      uri.to_s
    rescue URI::InvalidURIError
      nil
    end

    # Links a CI reported (details_url): like safe, but a query and fragment
    # are allowed, since CI log links carry one (?selected-node=27)
    def self.link(value)
      uri = URI.parse(value.to_s)
      return unless uri.is_a?(URI::HTTP) && uri.host.present?
      return if uri.userinfo || value.to_s.match?(/[[:cntrl:]]/)

      uri.to_s
    rescue URI::InvalidURIError
      nil
    end
  end
end
