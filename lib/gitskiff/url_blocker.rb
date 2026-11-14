module Gitskiff
  class UrlBlocker
    BlockedUrlError = Class.new(StandardError)

    class << self
      def validate!(url, schemes: [], allow_localhost: false, allow_local_network: true, allow_internal: true, return_address: false)
        return true if url.nil?
        allow_localhost, allow_local_network = is_allow_local?(allow_localhost, allow_local_network)

        # Param url can be a string, URI or Addressable::URI
        uri = parse_url(url)

        # Allow imports from the GitLab instance itself but only from the configured ports
        internal = allow_internal && internal?(uri)
        return true if internal && !return_address

        port = get_port(uri)
        validate_scheme!(uri.scheme, schemes)
        validate_hostname!(uri.hostname)

        begin
          addrs_info = Addrinfo.getaddrinfo(uri.hostname, port, nil, :STREAM).map do |addr|
            addr.ipv6_v4mapped? ? addr.ipv6_to_ipv4 : addr
          end
        rescue SocketError
          raise BlockedUrlError, "Hostname could not be resolved"
        end

        unless allow_localhost || internal
          validate_localhost!(addrs_info)
          validate_loopback!(addrs_info)
        end

        unless allow_local_network || internal
          validate_local_network!(addrs_info)
          validate_link_local!(addrs_info)
        end

        raise BlockedUrlError, "Hostname could not be resolved" if addrs_info.empty?

        return_address ? addrs_info.first.ip_address : true
      end

      # Resolve and validate once; Gitaly must use this exact address.
      def resolved_address!(url)
        # Git also accepts scp-style SSH URLs. Normalize for validation only.
        candidate = url.to_s
        unless candidate.include?('://')
          match = /\A(?:[^@\/]+@)?(\[[^\]]+\]|[^:\/]+):(.+)\z/.match(candidate)
          raise BlockedUrlError, "URI is invalid" unless match
          candidate = "ssh://#{match[1]}/#{match[2]}"
        end
        validate!(candidate, schemes: %w[http https git ssh], allow_localhost: false,
                  allow_local_network: false, return_address: true)
      end

      def is_allow_local?(allow_localhost, allow_local_network)
        [ allow_localhost, allow_local_network ]
      end

      def blocked_url?(*args, **kwargs)
        validate!(*args, **kwargs)

        false
      rescue BlockedUrlError
        true
      end

      def forbidden_fetch_url?(url)
        Gitskiff::UrlBlocker.blocked_url?(
          url,
          schemes: [ 'http', 'https', 'git' ],
          allow_localhost: false,
          allow_local_network: false)
      end

      private

      def get_port(uri)
        uri.port || uri.default_port || { "ssh" => 22, "git" => 9418 }[uri.scheme]
      end

      def parse_url(url)
        raise Addressable::URI::InvalidURIError if multiline?(url)

        Addressable::URI.parse(url)
      rescue Addressable::URI::InvalidURIError, URI::InvalidURIError
        raise BlockedUrlError, 'URI is invalid'
      end

      def multiline?(url)
        CGI.unescape(url.to_s) =~ /\n|\r/
      end

      def validate_scheme!(scheme, schemes)
        if scheme.blank? || (schemes.any? && !schemes.include?(scheme))
          raise BlockedUrlError, "Only allowed schemes are #{schemes.join(', ')}"
        end
      end

      def validate_hostname!(value)
        return if value.blank?
        return if (IPAddr.new(value) rescue nil)
        return if value =~ /\A\p{Alnum}/

        raise BlockedUrlError, 'Hostname or IP address invalid'
      end

      def validate_localhost!(addrs_info)
        local_ips = [ '::', '0.0.0.0' ]
        local_ips.concat(Socket.ip_address_list.map(&:ip_address))

        return if (local_ips & addrs_info.map(&:ip_address)).empty?

        raise BlockedUrlError, 'Requests to localhost are not allowed'
      end

      def validate_loopback!(addrs_info)
        return unless addrs_info.any? { |addr| addr.ipv4_loopback? || addr.ipv6_loopback? }

        raise BlockedUrlError, 'Requests to loopback addresses are not allowed'
      end

      def validate_local_network!(addrs_info)
        return unless addrs_info.any? { |addr| addr.ipv4_private? || addr.ipv6_sitelocal? || addr.ipv6_unique_local? }

        raise BlockedUrlError, 'Requests to the local network are not allowed'
      end

      def validate_link_local!(addrs_info)
        netmask = IPAddr.new('169.254.0.0/16')
        return unless addrs_info.any? { |addr| addr.ipv6_linklocal? || netmask.include?(addr.ip_address) }

        raise BlockedUrlError, 'Requests to the link local network are not allowed'
      end

      def internal?(uri)
        internal_web?(uri)
      end

      def internal_web?(uri)
        return false unless [ 'http', 'https' ].include?(uri.scheme)

        config.gitskiff.hosts.any? do |configured_host|
          allowed_uri = Addressable::URI.parse("//#{configured_host}")
          allowed_uri.hostname == uri.hostname &&
            (allowed_uri.port.blank? ? uri.port.blank? : allowed_uri.port == uri.port)
        end
      end

      def config
        Gitskiff.config
      end
    end
  end
end
