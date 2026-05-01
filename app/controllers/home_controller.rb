# frozen_string_literal: true

class HomeController < ApplicationController
  DASHBOARD_ACTIONS = %i[dashboard dashboard_repos dashboard_pull_requests dashboard_tickets dashboard_teams dashboard_events dashboard_repos_list].freeze
  before_action :authenticate_user!, only: DASHBOARD_ACTIONS
  layout 'dashboard', only: [ :dashboard ]

  def index
    redirect_to dashboard_path if user_signed_in?
  end

  def dashboard; end

  def dashboard_repos
    repos = current_user.repos
                        .joins(:namespace).readonly(false)
                        .reorder('namespaces.path asc, repos.name asc')
                        .includes(namespace: [ :team ])
                        .page(1).per(10)
    render json: {
      items: RepoSerializer.new(repos).as_json.map(&:deep_stringify_keys),
      total: repos.total_count
    }
  end

  def dashboard_pull_requests
    pr_base = current_user.cared_pull_requests.not_internal_repo
    service  = FilterContext.new(pr_base, { scope: 'all' }, 'pull_request')
    service.need_count = true
    prs = service.execute.distinct.page(1).per(10)
    render json: {
      items:        PullRequestSerializer.new(prs).as_json.map(&:deep_stringify_keys),
      open_count:   service.open_count.to_i,
      merged_count: service.merged_count.to_i,
      closed_count: service.close_count.to_i
    }
  end

  def dashboard_tickets
    base_tickets = ::Tickets::ListService.new(current_user, { scope: 'cared-by-me', state: 'open' })
                                         .exclude_private_repos
    state_counts = base_tickets.unscope(where: :state_int).unscope(:offset, :order).group(:state).count
    tickets      = base_tickets.includes(:author, :ticket_state, :project, :assignee).page(1).per(10)
    render json: {
      items:        TicketSerializer.new(tickets).as_json.map(&:deep_stringify_keys),
      open_count:   state_counts['open'].to_i,
      closed_count: state_counts['closed'].to_i
    }
  end

  def dashboard_teams
    teams = current_user.teams.page(1).per(20)
    render json: {
      items: TeamSerializer.new(teams).as_json.map(&:deep_stringify_keys)
    }
  end

  def dashboard_events
    events = Event.with_event(current_user.id, nil, 30)
    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )
    @events = EventSerializer.new(events, params: { current_user: })
                                               .as_json.map(&:deep_symbolize_keys)
    render 'events/list', layout: false
  end

  def dashboard_repos_list
    @q     = params[:q].to_s.strip
    @sort  = params[:sort].presence || 'updated'
    @type  = params[:type].presence || 'all'

    repos = current_user.repos
                        .joins(:namespace).readonly(false)
                        .includes(namespace: [ :team ], lang: [])

    repos = repos.where("repos.name ILIKE :q OR repos.path ILIKE :q", q: "%#{@q}%") if @q.present?

    repos = case @type
            when 'public'   then repos.where(visibility: 'public')
            when 'private'  then repos.where(visibility: 'private')
            when 'internal' then repos.where(visibility: 'internal')
            else repos
            end

    repos = case @sort
            when 'name'    then repos.reorder('repos.name asc')
            when 'stars'   then repos.reorder('repos.star_count desc nulls last')
            else                repos.reorder('repos.updated_at desc nulls last')
            end

    @repos = repos.page(params[:page] || 1).per(20)
    render 'home/repos_list', layout: false
  end

  def error_400
    render layout: 'error', status: 400
  end

  def error_401
    render layout: 'error', status: 401
  end

  def error_403
    render layout: 'error', status: 403
  end

  def error_404
    render layout: 'error', status: 404
  end

  def error_500
    render layout: 'error', status: 500
  end
end
