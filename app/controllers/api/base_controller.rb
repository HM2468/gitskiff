# frozen_string_literal: true

class Api::BaseController < ActionController::API
  include PunditCan

  before_action :authenticate_token!

  rescue_from ActiveRecord::RecordNotFound, with: :not_found

  private

  def current_user
    @current_user ||= begin
      token = access_token
      user = jwt_user(token) if token&.count('.') == 2
      user ||= if token
                 private_token_user = User.find_by_authentication_token(token)
                 if private_token_user
                   @except_cookie_user = true
                   private_token_user
                 else
                   oauth_access = OauthAccessToken.find_active_by_token(token)
                   render_unauthorized('Access token does not exist') and return unless oauth_access
                   render_unauthorized('Access token is expired') and return if oauth_access.expired?
                   render_unauthorized('Access token is wrong type') and return unless oauth_access.application.oauth_user?
                   @except_cookie_user = true
                   oauth_access.user
                 end
               elsif request.env['warden']&.authenticate?
                 @except_cookie_user = false
                 request.env['warden'].user
               end
      user&.set_login_ip(request.headers['X-Forwarded-For'] || request.env['REMOTE_ADDR'])
      user
    end
  end

  def authenticate_token!
    render json: { message: 'Login expired, no permission to access the resource', code: 40001 },
           status: :unauthorized unless current_user.present?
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
