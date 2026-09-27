# frozen_string_literal: true

class Api::BaseController < ActionController::API
  include PunditCan

  before_action :authenticate_token!
  before_action :enforce_scope!

  # action name ('*' = every action) => [resource, access]
  class_attribute :scope_requirements, instance_writer: false, default: {}

  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  # Declares the PAT scope an action needs, e.g.
  #   requires_scope 'repo:read'
  #   requires_scope 'repo:write', only: %i[create destroy]
  # Only enforced for requests authenticated with a personal access token; for
  # those, actions without a declaration are denied (management endpoints stay
  # out of reach of tokens by default).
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
      user ||= if token
                 personal_token_user(token) || oauth_token_user(token)
               elsif request.env['warden']&.authenticate?
                 @except_cookie_user = false
                 request.env['warden'].user
               end
      user
    end
  end

  # Set when the request authenticated with a personal access token
  attr_reader :current_personal_access_token

  def personal_token_user(token)
    pat = PersonalAccessToken.authenticate(token)
    return unless pat&.user&.active?

    pat.touch_last_used!
    @current_personal_access_token = pat
    @except_cookie_user = true
    pat.user
  end

  def oauth_token_user(token)
    oauth_access = OauthAccessToken.find_active_by_token(token)
    render_unauthorized('Access token does not exist') and return unless oauth_access
    render_unauthorized('Access token is expired') and return if oauth_access.expired?
    render_unauthorized('Access token is wrong type') and return unless oauth_access.application.oauth_user?
    @except_cookie_user = true
    oauth_access.user
  end

  def authenticate_token!
    render json: { message: 'Login expired, no permission to access the resource', code: 40001 },
           status: :unauthorized unless current_user.present?
  end

  def enforce_scope!
    pat = current_personal_access_token
    return if pat.nil?

    resource, access = scope_requirements[action_name] || scope_requirements['*']
    return if resource && pat.allows?(resource, access)

    message = resource ? "token requires #{resource}:#{access} scope" : 'endpoint is not available to personal access tokens'
    render json: { message: "403 Forbidden: #{message}", code: 40301 }, status: :forbidden
  end

  def paginate(records)
    records = Kaminari.paginate_array(records) if records.is_a?(Array)
    page     = (params[:page]     || 1).to_i
    per_page = (params[:per_page] || 20).to_i
    records  = records.page(page).per(per_page)
    set_pagination_headers(records)
    records
  end

  def not_found
    render json: { message: '404 Not Found' }, status: :not_found
  end

  def render_unauthorized(msg)
    render json: { message: "401 Unauthorized: #{msg}" }, status: :unauthorized
  end

  def render_error(message, status)
    render json: { message: }, status:
  end

  def access_token
    header = request.headers['Authorization']
    @access_token ||= params[:access_token]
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
    req_params = request.query_parameters.except('access_token')
    links = []
    links << pagination_link(req_params, records.prev_page, :prev) if records.prev_page
    links << pagination_link(req_params, records.next_page, :next) if records.next_page
    links << pagination_link(req_params, records.total_pages, :last) unless records.last_page?
    links << pagination_link(req_params, 1, :first) unless records.first_page?
    response.set_header('Link', links.join(', ')) if links.any?
    response.set_header('total_count', records.total_count.to_s)
    response.set_header('total_page', records.total_pages.to_s)
  end

  def pagination_link(req_params, page, rel)
    "<#{request.base_url}#{request.path}?#{req_params.merge(page:).to_query}>; rel='#{rel}'"
  end
end
