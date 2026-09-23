# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include PunditCan

  # Standard pagination sizes — single source of truth lives in Pageable
  # (shared with list services); pick the one that fits the content density.
  PAGE_SIZE_XS = Pageable::PAGE_SIZE_XS
  PAGE_SIZE_SM = Pageable::PAGE_SIZE_SM
  PAGE_SIZE_MD = Pageable::PAGE_SIZE_MD
  PAGE_SIZE_LG = Pageable::PAGE_SIZE_LG
  PAGE_SIZE_XL = Pageable::PAGE_SIZE_XL

  protect_from_forgery with: :exception

  rescue_from ActionController::RoutingError do |e|
    logger.warn "Routing error: #{e.message} (#{request.method} #{request.path})"
    render_404
  end

  before_action :set_locale

  helper_method :current_user, :logged_in?, :current_team, :current_namespace_kind,
                :current_namespace_path, :dashboard_path_for

  def current_namespace_kind
    request.env['gitskiff.namespace_kind']
  end

  def current_namespace_path
    params[:namespace]
  end

  def dashboard_path_for(namespace = nil, **options)
    namespace_path = dashboard_namespace_path(namespace || current_user)
    return root_path if namespace_path.blank?
    user_dashboard_path(namespace_path, **options)
  end

  private

  def current_user
    @current_user ||= warden.authenticate(scope: :user)
  end

  def current_team
    return nil if params[:namespace].blank?
    @current_team ||= Team.find_by(complete_path: params[:namespace]) ||
                      Team.find_by(path: params[:namespace])
  end

  def dashboard_namespace_path(namespace)
    case namespace
    when Team, Namespace
      namespace.complete_path.presence || namespace.path
    when User
      namespace.username
    else
      namespace.to_s.presence
    end
  end

  def logged_in?
    current_user.present?
  end

  def login_required
    return if logged_in?
    store_location
    redirect_to new_user_session_path, alert: I18n.t('unauthenticated')
  end

  def store_location
    session[:return_to] = request.original_url if request.get? && !request.xhr?
  end

  def render_403
    respond_to do |fmt|
      fmt.html { render template: 'home/error_403', layout: 'application', status: :forbidden }
      fmt.any  { head :forbidden }
    end
  end

  def render_404
    respond_to do |fmt|
      fmt.html { render template: 'home/error_404', layout: 'application', status: :not_found }
      fmt.any  { head :not_found }
    end
  end

  def set_locale
    if current_user
      I18n.locale = Users::LocaleService.new(current_user.id).get.to_sym
    else
      I18n.locale = I18n.default_locale
    end
  end

  def page_param
    [ params[:page].to_i, 1 ].max
  end

  def per_page_param(default: PAGE_SIZE_LG, max: 100)
    requested = params[:per_page].to_i
    requested > 0 ? [ requested, max ].min : default
  end

  def warden
    request.env['warden']
  end
end
