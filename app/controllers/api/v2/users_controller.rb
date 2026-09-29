# frozen_string_literal: true

class Api::V2::UsersController < Api::V2::BaseController
  include Api::V2::NamespaceScoped

  skip_before_action :load_namespace

  requires_scope 'user:read', only: %i[show events]
  requires_scope 'ticket:read', only: :tickets
  requires_scope 'pull_request:read', only: :pull_requests

  # GET /api/v2/user
  def show
    render_resource(current_user, as: :user, with_traits: :self)
  end

  # GET /api/v2/user/tickets
  # API `scope` values mapped onto Tickets::ListService scopes
  TICKET_SCOPES = { 'involved' => 'cared-by-me', 'assigned' => 'assigned-to-me', 'created' => 'created-by-me' }.freeze

  def tickets
    scope = params[:scope].presence || 'involved'
    return invalid_enum(:scope, TICKET_SCOPES.keys) unless TICKET_SCOPES.key?(scope)
    return unless load_filter_namespace

    list_params = params.permit(:search, :state, :sort, :repo_type, :repo_id).to_h.symbolize_keys
    base_tickets = ::Tickets::ListService.new(current_user, list_params.merge(scope: TICKET_SCOPES[scope]))
                                         .user_tickets
    base_tickets = base_tickets.where(tickets: namespace_ticket_condition) if @namespace

    if with_counts?
      counts = base_tickets.unscope(where: :state_id).unscope(:offset, :order)
                           .joins(:ticket_state).group('ticket_states.phase').count
      set_count_headers(TicketAttributes::STATE_PHASES.index_with { |phase| counts[phase] })
    end

    render_collection(base_tickets.includes(:author, :ticket_state, :assignee), as: :ticket)
  end

  # GET /api/v2/user/pull_requests
  # Only PRs I created or am asked to review; browsing every readable PR is
  # the repo pulls endpoint's job. readable_by still hides PRs of repos the
  # user can no longer read.
  PULL_REQUEST_SCOPES = %w[created-by-me review-by-me].freeze
  PULL_REQUEST_STATUSES = %w[open merged closed all].freeze

  def pull_requests
    scope = params[:scope].presence || 'created-by-me'
    return invalid_enum(:scope, PULL_REQUEST_SCOPES) if PULL_REQUEST_SCOPES.exclude?(scope)
    if params[:status].present? && PULL_REQUEST_STATUSES.exclude?(params[:status])
      return invalid_enum(:status, PULL_REQUEST_STATUSES)
    end
    return unless load_filter_namespace

    pull_requests = PullRequest.readable_by(current_user)
    pull_requests = scope == 'review-by-me' ? pull_requests.review_by(current_user) : pull_requests.authored(current_user)

    pull_requests = pull_requests.where(repos: { public: params[:repo_type] }) if params[:repo_type].present?
    pull_requests = pull_requests.where(repo_id: Repo.in_namespace(@namespace).select(:id)) if @namespace

    filter_params = params.permit(:scope, :search, :status, :sort, :repo_id).to_h.symbolize_keys

    service = Gitskiff::FilterService.new(pull_requests, filter_params, 'pull_request')
    service.need_count = with_counts?
    pull_requests = service.call.distinct

    if with_counts?
      set_count_headers(open: service.open_count, merged: service.merged_count, closed: service.close_count)
    end

    render_collection(pull_requests, as: :pull_request)
  end

  # GET /api/v2/user/events
  def events
    limit    = clamp_per_page(params[:limit], default: PAGE_SIZE_LG)
    prev_id  = params[:prev_id].to_s
    end_time = params[:end_time]
    scope    = params[:scope]

    events = case scope
             when 'my'
               Event.with_user(current_user.id, prev_id, limit, true, end_time)
             when 'all', '', nil
               Event.with_event(current_user.id, prev_id, limit)
             else
               team = current_user.teams.find_by_id(scope)
               if team.is_a?(Team)
                 event_params = { scope:, prev_id:, limit:, end_time: }
                 Teams::EventService.new(team, current_user, event_params, self)
                                    .perf_events(prev_id, limit)
               else
                 []
               end
             end

    events = Event.preload_data(
      events,
      [ :target, :team, :event_data_obj, :author, repo: :namespace ]
    )

    render_resource(events, as: :event)
  end

  private

  def with_counts?
    ActiveModel::Type::Boolean.new.cast(params[:with_counts]) || false
  end

  # X-Count-Open: 3, X-Count-Closed: 5, ...
  def set_count_headers(counts)
    counts.each { |state, count| response.headers["X-Count-#{state.to_s.camelize}"] = count.to_i.to_s }
  end

  # Optional ?namespace_path= filter; an unknown or hidden namespace is a 422
  def load_filter_namespace
    return true if params[:namespace_path].blank?

    @namespace = find_visible_namespace(params[:namespace_path])
    return true if @namespace

    validation_failed('namespace_path not found', { namespace_path: [ 'is invalid' ] })
    false
  end

  # Team tickets by team; repo issues of a user namespace by its repos
  def namespace_ticket_condition
    if @namespace.team?
      { team_id: @namespace.team.id }
    else
      { repo_id: Repo.in_namespace(@namespace).select(:id) }
    end
  end
end
