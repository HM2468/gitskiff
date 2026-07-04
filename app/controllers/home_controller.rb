# frozen_string_literal: true

class HomeController < ApplicationController
  before_action :authenticate_user!, only: [ :dashboard ]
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
      @repos = Repos::ListService.new(current_user, nil, params).call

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
        days_range.map { |d| rows[[ rid, d ]].to_i }
      end

    when 'pull_requests'
      pr_base = current_user.cared_pull_requests.not_internal_repo
      service = Gitskiff::FilterService.new(pr_base, { scope: 'all' }, 'pull_request')
      service.need_count = true
      @pull_requests  = service.call.distinct.page(page_param).per(per_page_param)
      @open_count     = service.open_count.to_i
      @merged_count   = service.merged_count.to_i
      @closed_count   = service.close_count.to_i

    when 'tickets'
      base = ::Tickets::ListService.new(current_user, { scope: 'cared-by-me', state: params[:state].presence || 'open' })
                                   .exclude_private_repos
      state_counts  = base.unscope(where: :state_id)
                          .unscope(:offset, :order)
                          .joins(:ticket_state)
                          .group('ticket_states.category')
                          .count
      @tickets      = base.includes(:author, :ticket_state, :assignee).page(page_param).per(per_page_param)
      @open_count   = state_counts['open'].to_i
      @closed_count = state_counts['closed'].to_i

    when 'teams'
      @teams = current_user.teams.page(page_param).per(per_page_param)

    when 'events'
      limit    = 15
      events   = Event.with_event(current_user.id, nil, limit)
      events   = Event.preload_data(events, [ :target, :team, :event_data_obj, :author, repo: :namespace ])
      @events  = EventSerializer.new(events, params: { current_user: })
                                .as_json.map(&:deep_symbolize_keys)
      @has_more = events.size == limit
      @prev_id  = events.last&.id
    end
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
