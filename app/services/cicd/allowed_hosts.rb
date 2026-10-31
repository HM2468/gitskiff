# frozen_string_literal: true

require 'ipaddr'

module Cicd
  # The private-network CI hosts an admin allows outbound triggers to reach
  # (system setting cicd.allowed_hosts): host names and IP ranges (CIDR or a
  # single address), separated by commas or whitespace. Entries that parse as
  # neither are ignored, so a typo never opens access.
  class AllowedHosts
    HOSTNAME = /\A(?=.{1,253}\z)[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?)*\z/i
    IP_ENTRY = %r{\A[\h:.]+(?:/\d{1,3})?\z}

    attr_reader :hostnames, :ranges

    def self.current = new(SystemSetting.get(:cicd, :allowed_hosts))

    def initialize(value)
      @hostnames = []
      @ranges = []
      value.to_s.split(/[\s,]+/).each do |entry|
        if (range = ip_range(entry))
          @ranges << range
        elsif normalize(entry).match?(HOSTNAME)
          @hostnames << normalize(entry)
        end
      end
      @hostnames.uniq!
    end

    # host: the URL's host name; ip: an address it resolved to
    def allowed?(host, ip = nil)
      return true if hostnames.include?(normalize(host.to_s))

      address = ip.is_a?(IPAddr) ? ip : (IPAddr.new(ip.to_s) if ip.present?)
      address.present? && ranges.any? { |range| range.family == address.family && range.include?(address) }
    rescue IPAddr::Error
      false
    end

    private

    def normalize(host) = host.downcase.delete_suffix('.')

    def ip_range(entry)
      return unless entry.match?(IP_ENTRY)

      IPAddr.new(entry)
    rescue IPAddr::Error
      nil
    end
  end
end
