# frozen_string_literal: true

require 'ipaddr'
require 'socket'

module Cicd
  # Where a trigger webhook may go. http(s) only; public addresses always,
  # loopback and private-network ones only when the host name or the address
  # is in cicd.allowed_hosts (Cicd::AllowedHosts); link-local (cloud metadata)
  # and unspecified addresses never. Every address the host resolves to is
  # checked, and the caller connects to one of the returned ones, so DNS
  # rebinding between the check and the request cannot redirect it.
  module OutboundUrl
    Blocked = Class.new(StandardError)

    LINK_LOCAL = [ IPAddr.new('169.254.0.0/16'), IPAddr.new('fe80::/10') ].freeze

    module_function

    # The IP addresses to connect to, in resolver order; raises Blocked
    def resolve!(url, allowed_hosts: AllowedHosts.current)
      uri = URI.parse(url.to_s)
      raise Blocked, 'only http(s) URLs are allowed' unless uri.is_a?(URI::HTTP) && uri.hostname.present?
      raise Blocked, 'URLs must not embed credentials' if uri.userinfo

      addresses = resolve(uri)
      raise Blocked, "#{uri.hostname} does not resolve" if addresses.empty?

      addresses.each do |address|
        raise Blocked, "#{address.ip_address} is not allowed" if never_allowed?(address)
        next if public?(address) || allowed_hosts.allowed?(uri.hostname, address.ip_address)

        raise Blocked, "#{uri.hostname} is a private address; an admin can allow it in the CI/CD system settings"
      end
      addresses.map(&:ip_address)
    rescue URI::InvalidURIError
      raise Blocked, 'invalid URL'
    end

    def resolve(uri)
      Addrinfo.getaddrinfo(uri.hostname, uri.port, nil, :STREAM)
              .map { |address| address.ipv6_v4mapped? ? address.ipv6_to_ipv4 : address }.uniq(&:ip_address)
    rescue SocketError
      []
    end

    def never_allowed?(address)
      ip = IPAddr.new(address.ip_address)
      LINK_LOCAL.any? { |range| range.family == ip.family && range.include?(ip) } ||
        address.ip_address.in?(%w[0.0.0.0 ::]) || address.ipv4_multicast? || address.ipv6_multicast?
    end

    def public?(address)
      !(address.ipv4_loopback? || address.ipv6_loopback? || address.ipv4_private? || address.ipv6_sitelocal? ||
        address.ipv6_unique_local? || own_address?(address))
    end

    # One of this host's own interfaces counts as localhost
    def own_address?(address) = Socket.ip_address_list.any? { |own| own.ip_address == address.ip_address }
  end
end
