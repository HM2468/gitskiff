# frozen_string_literal: true

module Auth
  # RSA-based request signing and verification for AK/SK (Access Key / Secret Key) auth.
  #
  # Used to authenticate webhook deliveries and external API integrations that
  # sign request parameters with a private RSA key stored in AccessSecretKey.
  #
  # Usage:
  #   svc = Auth::RsaService.new(app_key)
  #   svc.verify?(encrypt_str, params, access_key)  # => true / false
  #   svc.encrypt(params)                           # => base64 cipher string
  #   svc.create_kes                                # => [private_key, public_key]
  class RsaService
    class RsaError < Service::Error
      def initialize(message = nil)
        super(message, http_status: 401, error_type: :rsa_auth)
      end
    end

    EXPONENT = 3
    KEY_SIZE = 2048

    attr_reader :app_key

    def initialize(app_key)
      raise RsaError, I18n.t('auth.rsa.missing_app_key') if app_key.blank?

      # Accept both raw PEM and base64-encoded PEM.
      @app_key = base64?(app_key) ? Base64.decode64(app_key) : app_key
    end

    # Returns true if the signature is valid; false on any verification failure.
    def verify?(encrypt_str, params, access_key)
      verify!(encrypt_str, params, access_key)
    rescue RsaError
      false
    end

    # Raises RsaError if the signature is invalid.
    def verify!(encrypt_str, params, access_key)
      access = find_access_key!(app_key)
      raise RsaError, I18n.t('auth.rsa.no_permission') if app_key != access_key

      decrypted = decrypt(access.private_key, encrypt_str)
      need_uri_encode = app_key != 'gitskiff-go'
      expected = Digest::MD5.hexdigest(params_str(params, need_uri_encode))
      raise RsaError, I18n.t('auth.rsa.signature_mismatch') unless decrypted == expected

      true
    end

    # Encrypt a params hash with the stored public key. Returns a base64 string.
    def encrypt(params = {})
      access = find_access_key!(app_key)
      _encrypt(access.public_key, params_str(params))
    end

    # Encrypt an arbitrary string with the stored public key.
    def encrypt_string(str)
      access = find_access_key!(app_key)
      _encrypt(access.public_key, str.to_s)
    end

    # Encrypt a params hash serialised as sorted JSON.
    def encrypt_json(params = {})
      access = find_access_key!(app_key)
      _encrypt(access.public_key, params.sort.to_h.to_json)
    end

    # Generate and persist an RSA key pair for this app_key if one doesn't exist.
    # Returns [private_key_b64, public_key_b64].
    def create_kes
      existing = AccessSecretKey.find_by(app_key:)
      return [ existing.private_key, existing.public_key ] if existing.present?

      rsa         = OpenSSL::PKey::RSA.generate(KEY_SIZE, EXPONENT)
      private_key = Base64.strict_encode64(rsa.to_pem)
      public_key  = Base64.strict_encode64(rsa.public_key.to_pem)

      AccessSecretKey.create!(app_key:, private_key:, public_key:)
      [ private_key, public_key ]
    rescue => ex
      Gitskiff::AppLogger.error("Auth::RsaService#create_kes error=#{ex.message}")
      raise RsaError, I18n.t('auth.rsa.key_generation_failed')
    end

    # Build a canonical query string from a params hash or an existing query string.
    # Sorting keys ensures consistent signing regardless of insertion order.
    def params_str(params = {}, need_uri_encode = false)
      return '' if params.blank?

      if params.is_a?(String)
        return params.split('&').sort.join('&')
      end

      params.sort.map do |k, v|
        val = need_uri_encode ? url_encode_params(v) : v
        "#{k}=#{val}"
      end.join('&')
    end

    private

    def find_access_key!(key)
      access = AccessSecretKey.find_by(app_key: key)
      raise RsaError, I18n.t('auth.rsa.no_permission') if access.blank?
      access
    end

    # Returns true if the value looks like a base64-encoded string.
    def base64?(value)
      value.is_a?(String) && Base64.encode64(Base64.decode64(value)).strip == value.strip
    end

    def url_encode_params(val = '')
      return val unless val.is_a?(String)
      URI.encode_www_form_component(val)
    end

    def _encrypt(public_key, str)
      rsa = OpenSSL::PKey::RSA.new(Base64.decode64(public_key))
      # Sign the MD5 digest of the canonical string, not the raw string,
      # to keep the RSA block size manageable for 2048-bit keys.
      digest      = Digest::MD5.hexdigest(str)
      cipher_text = rsa.public_encrypt(digest)
      Base64.strict_encode64(cipher_text)
    rescue => ex
      Gitskiff::AppLogger.error("Auth::RsaService#_encrypt error=#{ex.message}")
      raise RsaError, I18n.t('auth.rsa.encrypt_failed')
    end

    def decrypt(private_key, str)
      rsa = OpenSSL::PKey::RSA.new(Base64.decode64(private_key))
      rsa.private_decrypt(Base64.decode64(str))
    rescue => ex
      Gitskiff::AppLogger.error("Auth::RsaService#decrypt error=#{ex.message}")
      raise RsaError, I18n.t('auth.rsa.decrypt_failed')
    end
  end
end

# Backward-compatibility alias used by web_hook.rb:
#   Authorization::AkSk::RsaService.new(app_key).encrypt(params)
# Remove after that call site is updated to Auth::RsaService.
module Authorization
  module AkSk
    RsaService = Auth::RsaService
  end
end
