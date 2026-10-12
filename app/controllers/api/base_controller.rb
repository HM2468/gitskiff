# frozen_string_literal: true

class Api::BaseController < ActionController::API
  include PunditCan
  include PageSizes
  # MCP tokens are accepted only on requests the MCP service signs
  include InternalSignature

  before_action :authenticate_token!
  before_action :enforce_scope!

  # action name ('*' = every action) => [resource, access]
  class_attribute :scope_requirements, instance_writer: false, default: {}

  # Registered first so the specific handlers below take precedence
  rescue_from StandardError, with: :internal_error
  rescue_from ActiveRecord::RecordNotFound, with: :not_found
  rescue_from ActionController::ParameterMissing, with: :parameter_missing
  rescue_from Pundit::NotAuthorizedError, with: :forbidden

  # Declares the token scope an action needs, e.g.
  #   requires_scope 'repo:read'
  #   requires_scope 'repo:write', only: %i[create destroy]
  # Enforced for personal access tokens and OAuth tokens; for those, actions
  # without a declaration are denied (management endpoints stay out of reach
  # of tokens by default).
  def self.requires_scope(scope, only: nil)
    resource, access = scope.to_s.split(':', 2)
    unless PersonalAccessToken::RESOURCES.include?(resource) && PersonalAccessToken::ACCESS_LEVELS.key?(access)
      raise ArgumentError, "unknown scope #{scope.inspect}"
    end

    actions = only ? Array(only).map(&:to_s) : [ '*' ]
    self.scope_requirements = scope_requirements.merge(actions.index_with { [ resource, access ] })
  end

  private

  def current_user
    @current_user ||= begin
      token = access_token
      user = jwt_user(token) if token&.count('.') == 2
      # Token only: no cookie-session fallback, since ActionController::API has
      # no CSRF protection
      user ||= personal_token_user(token) || oauth_token_user(token) if token
      user
    end
  end

  # The PersonalAccessToken / OauthAccessToken (ScopedToken) the request
  # authenticated with; nil for JWT
  attr_reader :current_scoped_token

  def personal_token_user(token)
    scoped_token_user(PersonalAccessToken.authenticate(token))
  end

  def oauth_token_user(token)
    oauth_access = OauthAccessToken.authenticate(token)
    return unless oauth_access&.application&.oauth_user?

    scoped_token_user(oauth_access) if oauth_access.for_api? || (oauth_access.for_mcp? && internal_signature_error.nil?)
  end

  def scoped_token_user(scoped_token)
    return unless scoped_token&.user&.active?

    scoped_token.touch_last_used!
    @current_scoped_token = scoped_token
    scoped_token.user
  end

  def authenticate_token!
    render_unauthorized('A valid access token is required') unless current_user.present?
  end

  def enforce_scope!
    scoped_token = current_scoped_token
    return if scoped_token.nil?

    resource, access = scope_requirements[action_name] || scope_requirements['*']
    return if resource && scoped_token.allows?(resource, access)

    message = resource ? "Token requires #{resource}:#{access} scope" : 'Endpoint is not available to access tokens'
    render_api_error(code: 'insufficient_scope', status: :forbidden, message:,
                     details: resource ? { required_scope: "#{resource}:#{access}" } : {})
  end

  def paginate(records)
    records = Kaminari.paginate_array(records) if records.is_a?(Array)
    page    = [ params[:page].to_i, DEFAULT_PAGE ].max
    records = records.page(page).per(clamp_per_page(params[:per_page], default: PAGE_SIZE_LG))
    set_pagination_headers(records)
    records
  end

  # Error body shared by every API version:
  #   { "error": { "code": "not_found", "message": "...", "details": {} } }
  def render_api_error(code:, status:, message:, details: {})
    render json: { error: { code:, message:, details: } }, status:
  end

  def not_found(_exception = nil)
    render_api_error(code: 'not_found', status: :not_found, message: 'Resource not found')
  end

  def forbidden(_exception = nil)
    render_api_error(code: 'forbidden', status: :forbidden, message: 'You do not have permission to perform this action')
  end

  # RFC 9728: points OAuth clients (AI agents) at the API's resource metadata
  def render_unauthorized(message)
    response.set_header('WWW-Authenticate', %(Bearer realm="Gitskiff", resource_metadata="#{OauthResources.api_metadata_url}"))
    render_api_error(code: 'unauthorized', status: :unauthorized, message:)
  end

  def validation_failed(message, details = {})
    render_api_error(code: 'validation_failed', status: :unprocessable_entity, message:, details:)
  end

  ERROR_CODES = {
    400 => 'bad_request', 401 => 'unauthorized', 403 => 'forbidden', 404 => 'not_found',
    409 => 'conflict', 422 => 'validation_failed', 429 => 'rate_limited'
  }.freeze

  def render_error(message, status)
    render_api_error(code: ERROR_CODES.fetch(Rack::Utils.status_code(status), 'error'), status:, message:)
  end

  def parameter_missing(exception)
    validation_failed(exception.message, { exception.param => [ 'is missing' ] })
  end

  # Never echoes the exception text; development keeps the Rails error page
  def internal_error(exception)
    raise exception if Rails.application.config.consider_all_requests_local

    Rails.logger.error("#{exception.class}: #{exception.message}\n#{Array(exception.backtrace).first(20).join("\n")}")
    render_api_error(code: 'internal_error', status: :internal_server_error, message: 'Internal server error')
  end

  # Headers only: a ?access_token= query parameter would end up in proxy
  # access logs and Referer headers
  def access_token
    header = request.headers['Authorization']
    @access_token ||= from_basic_authorization(header)
    @access_token ||= from_bearer_authorization(header, /^token /i)
    @access_token ||= from_bearer_authorization(header, /^Bearer /i)
    @access_token ||= request.headers['Private-Token'] || request.headers['PRIVATE-TOKEN']
  end

  def jwt_user(token)
    jwt = Gitskiff::Auth::JwtAuthenticator.new(token)
    jwt.user
  end

  def from_basic_authorization(header)
    return unless header&.match?(/^Basic /i)
    encoded = header.gsub(/^Basic /i, '')
    _, token = Base64.decode64(encoded).split(/:/, 2)
    token
  end

  def from_bearer_authorization(header, pattern)
    return unless header&.match?(pattern)
    header.gsub(pattern, '')
  end

  def set_pagination_headers(records)
    req_params = request.query_parameters
    links = []
    links << pagination_link(req_params, records.prev_page, :prev) if records.prev_page
    links << pagination_link(req_params, records.next_page, :next) if records.next_page
    # total_pages is 0 for an empty result; never link to page 0
    links << pagination_link(req_params, records.total_pages, :last) if records.current_page < records.total_pages
    links << pagination_link(req_params, 1, :first) unless records.first_page?
    response.set_header('Link', links.join(', ')) if links.any?
    response.set_header('X-Total-Count', records.total_count.to_s)
    response.set_header('X-Total-Pages', records.total_pages.to_s)
  end

  # RFC 8288: rel values are double-quoted
  def pagination_link(req_params, page, rel)
    %(<#{request.base_url}#{request.path}?#{req_params.merge('page' => page).to_query}>; rel="#{rel}")
  end
end
