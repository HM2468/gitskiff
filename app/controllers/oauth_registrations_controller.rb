# frozen_string_literal: true

# OAuth dynamic client registration (RFC 7591), POST /oauth/register: lets an
# AI agent register itself before the authorization code + PKCE flow. Only
# public clients (no secret) are registered; the user still approves every
# authorization on the consent page, which marks these clients unverified.
# Unused registrations are removed by Oauth::DynamicClientCleanupJob.
class OauthRegistrationsController < ActionController::API
  GRANT_TYPES    = %w[authorization_code refresh_token].freeze
  RESPONSE_TYPES = %w[code].freeze
  MAX_REDIRECT_URIS = 10
  MAX_URI_LENGTH    = 2000
  MAX_NAME_LENGTH   = 64
  # Private-use schemes of native apps (RFC 8252 7.1) are fine; these are not
  FORBIDDEN_SCHEMES = %w[javascript data file vbscript about blob].freeze

  class InvalidMetadata < StandardError
    attr_reader :code

    def initialize(code, message)
      @code = code
      super(message)
    end
  end

  # In-process test requests share one remote IP and the counter lives in
  # Redis (persistent across runs), so the test environment gets a ceiling
  # high enough to never trip; production keeps 20/hour/IP.
  rate_limit to: Rails.env.test? ? 100_000 : 20, within: 1.hour, by: -> { request.remote_ip },
             with: -> { render_error('rate_limited', 'Too many client registrations, try again later', :too_many_requests) }

  rescue_from InvalidMetadata do |e|
    render_error(e.code, e.message)
  end

  def create
    redirect_uris = redirect_uris!
    grant_types = list_param!('grant_types', GRANT_TYPES, default: GRANT_TYPES)
    list_param!('response_types', RESPONSE_TYPES, default: RESPONSE_TYPES)
    auth_method = metadata['token_endpoint_auth_method'].presence || 'none'
    unless auth_method == 'none'
      raise InvalidMetadata.new('invalid_client_metadata', 'Only public clients (token_endpoint_auth_method "none") can register')
    end

    application = OauthApplication.new(
      name: client_name(redirect_uris), description: '', site_url: client_uri, logo: nil,
      redirect_uri: redirect_uris.join("\n"), scopes: scope!, confidential: false, dynamically_registered: true
    )
    unless application.save
      code = application.errors.include?(:redirect_uri) ? 'invalid_redirect_uri' : 'invalid_client_metadata'
      raise InvalidMetadata.new(code, application.errors.full_messages.to_sentence)
    end

    response.set_header('Cache-Control', 'no-store')
    render status: :created, json: {
      client_id: application.uid,
      client_id_issued_at: application.created_at.to_i,
      client_name: application.name,
      client_uri: application.site_url.presence,
      redirect_uris:,
      grant_types:,
      response_types: RESPONSE_TYPES,
      token_endpoint_auth_method: 'none',
      scope: application.scopes.to_s.presence
    }.compact
  end

  private

  # JSON body (RFC 7591 3.1)
  def metadata
    @metadata ||= request.request_parameters
  end

  def redirect_uris!
    uris = metadata['redirect_uris']
    unless uris.is_a?(Array) && uris.any? && uris.size <= MAX_REDIRECT_URIS && uris.all?(String)
      raise InvalidMetadata.new('invalid_redirect_uri', "redirect_uris must list 1-#{MAX_REDIRECT_URIS} URIs")
    end

    invalid = uris.reject { |uri| acceptable_redirect_uri?(uri) }
    if invalid.any?
      raise InvalidMetadata.new('invalid_redirect_uri',
                                "Redirect URIs must be https, http on a loopback host, or a native app scheme: #{invalid.join(', ')}")
    end

    uris.uniq
  end

  def acceptable_redirect_uri?(raw)
    return false if raw.size > MAX_URI_LENGTH || raw.match?(/\s/)

    uri = URI.parse(raw)
    return false if uri.scheme.blank? || uri.fragment

    case uri.scheme.downcase
    when 'https' then uri.host.present?
    when 'http'  then OauthApplication::LOOPBACK_HOSTS.include?(uri.host)
    else !FORBIDDEN_SCHEMES.include?(uri.scheme.downcase)
    end
  rescue URI::InvalidURIError
    false
  end

  def list_param!(key, allowed, default:)
    values = metadata[key]
    return default if values.nil?

    unless values.is_a?(Array) && values.all?(String) && (values - allowed).empty? && values.any?
      raise InvalidMetadata.new('invalid_client_metadata', "#{key} must be a subset of #{allowed.join(', ')}")
    end

    values
  end

  # Space separated; blank lets the client request any configured scope
  def scope!
    requested = metadata['scope'].to_s.split
    unknown = requested - Doorkeeper.config.scopes.to_a
    raise InvalidMetadata.new('invalid_client_metadata', "Unknown scopes: #{unknown.join(' ')}") if unknown.any?

    requested.uniq.join(' ')
  end

  # The name shows on the consent page and in the authorization notice email
  # (Markdown), so keep letters, digits and a few separators only
  def client_name(redirect_uris)
    name = metadata['client_name'].to_s.gsub(/[^\p{L}\p{M}\p{N}\p{Zs}._\-+&'()]/, '').squish
    name = name.truncate(MAX_NAME_LENGTH, omission: '').strip
    name.presence || URI.parse(redirect_uris.first).host.presence || 'OAuth client'
  end

  def client_uri
    uri = URI.parse(metadata['client_uri'].to_s)
    uri.is_a?(URI::HTTPS) && uri.host.present? && uri.to_s.size <= MAX_URI_LENGTH ? uri.to_s : ''
  rescue URI::InvalidURIError
    ''
  end

  def render_error(error, description, status = :bad_request)
    render json: { error:, error_description: description }, status:
  end
end
