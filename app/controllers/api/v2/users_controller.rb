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

  # GET /api/v2/user/tickets — same list as the user home tickets page
  def tickets
    service = ::Users::TicketsService.new(current_user, list_params(:scope, *::Users::TicketsService::FILTER_KEYS))
    return invalid_enum(:scope, ::Users::TicketsService::SCOPES.keys) unless service.valid_scope?
    return unless load_filter_namespace

    tickets = service.call(with_counts: with_counts?, namespace: @namespace)
    set_count_headers(service.counts) if with_counts?
    render_collection(tickets.includes(:author, :ticket_state, :assignee), as: :ticket)
  end

  # GET /api/v2/user/pull_requests — same list as the user home pull requests page
  def pull_requests
    service = ::Users::PullRequestsService.new(current_user,
                                               list_params(:scope, :status, :repo_type, *::Users::PullRequestsService::FILTER_KEYS))
    return invalid_enum(:scope, ::Users::PullRequestsService::SCOPES) unless service.valid_scope?
    return invalid_enum(:status, ::Users::PullRequestsService::STATUSES) unless service.valid_status?
    return unless load_filter_namespace

    pull_requests = service.call(with_counts: with_counts?, namespace: @namespace)
    set_count_headers(service.counts) if with_counts?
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
               team = current_user.accessible_teams.find_by_id(scope)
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

  def list_params(*keys) = params.permit(*keys).to_h.symbolize_keys

  def with_counts?
    ActiveModel::Type::Boolean.new.cast(params[:with_counts]) || false
  end

  # One header per key, words joined by hyphens: X-Count-Not-Started: 3,
  # X-Count-Resolved: 5 (ticket phases), X-Count-Merged: 2 (pull requests)
  def set_count_headers(counts)
    counts.each do |state, count|
      response.headers["X-Count-#{state.to_s.split('_').map(&:capitalize).join('-')}"] = count.to_i.to_s
    end
  end

  # Optional ?namespace_path= filter; an unknown or hidden namespace is a 422
  def load_filter_namespace
    return true if params[:namespace_path].blank?

    @namespace = find_visible_namespace(params[:namespace_path])
    return true if @namespace

    validation_failed('namespace_path not found', { namespace_path: [ 'is invalid' ] })
    false
  end
end
