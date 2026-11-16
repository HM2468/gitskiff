# frozen_string_literal: true

module Gitskiff
  module Auth
    # Shared-secret HMAC request signing for the /api/v1/internal/* machine
    # API. Used on both sides: Rails signs outbound calls to lfsd's
    # /admin/* endpoints (see Repos::LfsObjectsService), and verifies
    # inbound calls from the golang services (see
    # Api::V1::Internal::BaseController#require_internal_signature!). The wire
    # format must match golang/auth exactly:
    #
    #   signing_string = "{METHOD}\n{PATH}\n{TIMESTAMP}\n{NONCE}\n{BODY_SHA256_HEX}"
    #   signature      = hex(HMAC-SHA256(secret, signing_string))
    #
    # PATH is the request target as sent: the path plus "?query" when there
    # is one (request.fullpath, Go's url.URL.RequestURI()).
    class InternalSigner
      HEADER_TIMESTAMP = 'X-Internal-Timestamp'
      HEADER_NONCE = 'X-Internal-Nonce'
      HEADER_SIGNATURE = 'X-Internal-Signature'

      class << self
        # Returns the three request headers to attach to an outbound
        # request signed with secret.
        def sign_headers(secret, method:, path:, body: '')
          timestamp = Time.current.to_i.to_s
          nonce = SecureRandom.hex(16)
          signature = compute_signature(secret, method:, path:, timestamp:, nonce:, body:)

          {
            HEADER_TIMESTAMP => timestamp,
            HEADER_NONCE => nonce,
            HEADER_SIGNATURE => signature
          }
        end

        def compute_signature(secret, method:, path:, timestamp:, nonce:, body:)
          signing_string = [ method.to_s.upcase, path, timestamp, nonce, Digest::SHA256.hexdigest(body.to_s) ].join("\n")
          OpenSSL::HMAC.hexdigest('SHA256', secret, signing_string)
        end
      end
    end
  end
end
