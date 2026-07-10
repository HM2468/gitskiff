# frozen_string_literal: true

class ApplicationController < ActionController::Base
  include PunditCan

  # Standard pagination sizes — pick the one that fits the content density.
  PAGE_SIZE_SM = 5   # compact lists (releases, milestones)
  PAGE_SIZE_MD = 10  # medium-density lists (events, dashboard feeds)
  PAGE_SIZE_LG = 20  # standard tables (tags, branches, wiki history)
  PAGE_SIZE_XL = 50  # large datasets (commits, contributors)

  protect_from_forgery with: :exception

  before_action :set_locale

  helper_method :current_user, :logged_in?, :current_team, :current_namespace_kind, :current_namespace_path

  def current_namespace_kind
    request.env['gitskiff.namespace_kind']
  end

  def current_namespace_path
    params[:namespace]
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
