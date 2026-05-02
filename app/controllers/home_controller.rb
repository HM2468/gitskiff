# frozen_string_literal: true

class HomeController < ApplicationController
  DASHBOARD_ACTIONS = %i[dashboard dashboard_repos dashboard_pull_requests dashboard_tickets dashboard_teams].freeze
  before_action :authenticate_user!, only: DASHBOARD_ACTIONS
  layout 'dashboard', only: [ :dashboard ]

  def index
    redirect_to dashboard_path if user_signed_in?
  end

  def dashboard
    @scope = VALID_SCOPES.include?(params[:scope]) ? params[:scope] : 'events'

    case @scope
    when 'repos'
      @q    = params[:q].to_s.strip
      @sort = params[:sort].presence || 'updated'
      @type = params[:type].presence || 'all'
      @repos = Repos::ListService.new(current_user, nil, params).execute

      repo_ids = @repos.map(&:id)
      latest_event_ids = Event.where(repo_id: repo_ids)
                              .select('DISTINCT ON (repo_id) id, repo_id')
                              .order('repo_id, created_at DESC')
      @latest_event_by_repo = Event.where(id: latest_event_ids.map(&:id))
                                   .includes(:author).index_by(&:repo_id)

      since = 30.days.ago.beginning_of_day
      rows  = Event.code_push
                   .where(repo_id: repo_ids)
                   .where('created_at >= ?', since)
                   .group(:repo_id, "DATE(created_at AT TIME ZONE 'UTC')")
                   .count
      days_range = (0..29).map { |i| (Date.today - (29 - i)) }
      @push_sparklines = repo_ids.index_with do |rid|
        days_range.map { |d| rows[ [rid, d] ].to_i }
      end
      @starred_repo_ids = Star.where(creator_id: current_user.id, repo_id: repo_ids).pluck(:repo_id).to_set

    when 'pull_requests'
      pr_base = current_user.cared_pull_requests.not_internal_repo
      service = FilterContext.new(pr_base, { scope: 'all' }, 'pull_request')
      service.need_count = true
      @pull_requests  = service.execute.distinct.page(params[:page]).per(20)
      @open_count     = service.open_count.to_i
      @merged_count   = service.merged_count.to_i
      @closed_count   = service.close_count.to_i

    when 'tickets'
      base = ::Tickets::ListService.new(current_user, { scope: 'cared-by-me', state: params[:state].presence || 'open' })
                                   .exclude_private_repos
      state_counts  = base.unscope(where: :state_int).unscope(:offset, :order).group(:state).count
      @tickets      = base.includes(:author, :ticket_state, :project, :assignee).page(params[:page]).per(20)
      @open_count   = state_counts['open'].to_i
      @closed_count = state_counts['closed'].to_i

    when 'teams'
      @teams = current_user.teams.page(params[:page]).per(20)

    when 'events'
      events   = Event.with_event(current_user.id, nil, 30)
      events   = Event.preload_data(events, [ :target, :team, :event_data_obj, :author, repo: :namespace ])
      @events  = EventSerializer.new(events, params: { current_user: })
                                .as_json.map(&:deep_symbolize_keys)
    end
  end

  # ── Sidebar JSON data endpoints ─────────────────────────────────────────────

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
    pr_base  = current_user.cared_pull_requests.not_internal_repo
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

  private

  VALID_SCOPES = %w[events repos tickets pull_requests teams].freeze
end
