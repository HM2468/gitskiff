# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include PunditCan
  include PageSizes

  protect_from_forgery with: :exception

  rescue_from ActionController::RoutingError do |e|
    logger.warn "Routing error: #{e.message} (#{request.method} #{request.path})"
    render_404
  end

  before_action :set_locale
  # No page opens without signing in: Devise's own pages (sign in / up,
  # password, confirmation) are the exception, and the few endpoints that
  # carry their own credential skip it (unsubscribe tokens, error pages)
  before_action :authenticate_user!, unless: :devise_controller?
  before_action :require_password_change

  helper_method :current_user, :logged_in?, :current_team, :current_namespace_kind,
                :current_namespace_path, :dashboard_path_for, :viewer_time_zone, :current_theme,
                :flyout_menus

  # The data of the layout menus the icon rail opens on hover (FlyoutMenus):
  # one per request, also in the views
  def flyout_menus
    @flyout_menus ||= FlyoutMenus.new(current_user, current_team, params.to_unsafe_h)
  end

  def current_namespace_kind
    request.env['gitskiff.namespace_kind']
  end

  def current_namespace_path
    params[:namespace]
  end

  def dashboard_path_for(namespace = nil, **options)
    namespace_path = dashboard_namespace_path(namespace || current_user)
    return root_path if namespace_path.blank?
    user_workspaces_path(namespace_path, **options)
  end

  private

  # Search-hit marking shared by the team ticket list and the repo issue
  # list (?q= from their filter bar): per-row title/snippet headlines for
  # the current page.
  def ticket_headlines(team, tickets)
    query = Search::Query.new(params[:q].to_s.strip, ticket: true)
    return {} unless %i[fulltext substring].include?(query.mode)

    Search::Tickets::Headlines.new(team:, query:).call(tickets)
  end

  # Stimulus values for marking search hits inside an opened ticket's
  # description (?q= carried on the row link).
  def ticket_search_mark(ticket)
    Search::Query.new(params[:q].to_s, ticket: true).mark_values(ticket.description)
  end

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

  # An account whose password was set by an admin must choose its own before
  # using the site; only the password page and Devise (sign out) stay open
  def require_password_change
    return unless current_user&.need_change_password?
    return if devise_controller? || (controller_name == 'profiles' && %w[password update_password].include?(action_name))
    return head(:forbidden) unless request.format.html?

    redirect_to profile_password_path(namespace: current_user.username), alert: t('profiles.password.change_required')
  end

  # The viewer's browser zone for day boundaries — today, this week, per-day
  # groupings; instants stay UTC (see LocalDay). An explicit `timezone`
  # parameter wins (date-paged endpoints), then the `tz` cookie
  # lib/time_format.js keeps for plain page loads, then UTC.
  def viewer_time_zone
    @viewer_time_zone ||= begin
      explicit = params[LocalDay::PARAM]
      LocalDay.zone(LocalDay.iana?(explicit) ? explicit : cookies[LocalDay::COOKIE])
    end
  end

  # The color theme of <html data-theme> (Users::ThemeService); guests see
  # the default
  def current_theme
    @current_theme ||= current_user ? Users::ThemeService.new(current_user.id).get : Users::ThemeService::DEFAULT_THEME
  end

  def set_locale
    if current_user
      I18n.locale = Users::LocaleService.new(current_user.id).get.to_sym
      remember_locale(I18n.locale)
    else
      I18n.locale = I18n.default_locale
    end
  end

  # The gateway cannot read the Redis-stored locale, so the user's locale is
  # mirrored in a cookie for its static 5xx pages. Signed-out requests keep
  # the last value: the same browser most likely belongs to the same person.
  def remember_locale(locale)
    return if cookies[Users::LocaleService::COOKIE] == locale.to_s

    cookies[Users::LocaleService::COOKIE] = {
      value: locale.to_s, expires: 1.year, httponly: true, same_site: :lax, secure: request.ssl?
    }
  end

  def page_param(key = :page)
    [ params[key].to_i, DEFAULT_PAGE ].max
  end

  def per_page_param(default: PAGE_SIZE_LG, max: 100)
    requested = params[:per_page].to_i
    requested > 0 ? [ requested, max ].min : default
  end

  def warden
    request.env['warden']
  end
end
