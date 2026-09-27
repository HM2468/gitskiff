# frozen_string_literal: true

class Api::V2::UsersController < Api::V2::BaseController
  requires_scope 'user:read', only: %i[show teams events]
  requires_scope 'repo:read', only: :repos
  requires_scope 'ticket:read', only: :tickets
  requires_scope 'pull_request:read', only: :pull_requests

  # GET /api/v2/user
  def show
    render_resource(current_user, as: :user, with_traits: :self)
  end

  # GET /api/v2/user/teams
  def teams
    render_collection(current_user.teams, as: :team)
  end

  # GET /api/v2/user/repos
  def repos
    # `all` is a no-op for both filters, so it never counts toward the conflict
    type       = params[:type].presence_in(%w[public private])
    visibility = params[:visibility].presence_in(%w[public private])

    if type
      if visibility || params[:affiliation].present?
        return render_error('If you specify visibility or affiliation, you cannot specify type.', :unprocessable_entity)
      end
      repos = filter_repos_by_type(type)
    else
      repos = filter_repos_by_affiliation(params[:affiliation])
      repos = filter_repos_by_visibility(repos, visibility) if visibility
    end

    repos = repos.search(params[:q]) if params[:q].present?
    repos = sort_repos(repos)
    render_collection(repos.includes(namespace: [ :team, :user ]), as: :repo)
  end

  # GET /api/v2/user/tickets
  # API `scope` values mapped onto Tickets::ListService scopes
  TICKET_SCOPES = { 'involved' => 'cared-by-me', 'assigned' => 'assigned-to-me', 'created' => 'created-by-me' }.freeze

  def tickets
    scope = params[:scope].presence || 'involved'
    unless TICKET_SCOPES.key?(scope)
      return validation_failed("scope must be one of: #{TICKET_SCOPES.keys.join(', ')}", { scope: [ 'is invalid' ] })
    end

    list_params = params.permit(:search, :state, :sort, :repo_type, :repo_id).to_h.symbolize_keys
    base_tickets = ::Tickets::ListService.new(current_user, list_params.merge(scope: TICKET_SCOPES[scope]))
                                         .user_tickets

    if with_counts?
      counts = base_tickets.unscope(where: :state_id).unscope(:offset, :order)
                           .joins(:ticket_state).group('ticket_states.phase').count
      set_count_headers(TicketAttributes::STATE_PHASES.index_with { |phase| counts[phase] })
    end

    render_collection(base_tickets.includes(:author, :ticket_state, :assignee), as: :ticket)
  end

  # GET /api/v2/user/pull_requests
  def pull_requests
    pull_requests = case params[:scope]
                    when 'review-by-me'
                      PullRequest.not_internal_repo.review_by(current_user)
                    when 'created-by-me'
                      PullRequest.not_internal_repo.authored(current_user)
                    else
                      current_user.cared_pull_requests.not_internal_repo
                    end

    pull_requests = pull_requests.where(repos: { public: params[:repo_type] }) if params[:repo_type].present?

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
      [ :target, :team, :event_data_obj, :author, repo: :namespace ],
      ticket: :type_name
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

  SORT_DIRECTIONS = %w[asc desc].freeze

  def sort_repos(repos)
    sort = case params[:sort]
           when 'created'   then 'created_at'
           when 'updated'   then 'updated_at'
           when 'pushed'    then 'last_push_at'
           else 'full_name'
           end

    if sort == 'full_name'
      direction = sort_direction('asc')
      repos.joins(:namespace).readonly(false).reorder("namespaces.path #{direction}, repos.name #{direction}")
    else
      repos.reorder(sort => sort_direction('desc'))
    end
  end

  # Whitelisted: anything else falls back to the default instead of reaching SQL
  def sort_direction(default)
    SORT_DIRECTIONS.include?(params[:direction].to_s.downcase) ? params[:direction].to_s.downcase : default
  end

  def filter_repos_by_affiliation(affiliation)
    return current_user.personal_repos if affiliation.blank?

    ids = []
    parts = affiliation.split(',').map(&:strip)
    ids << current_user.personal_repos.pluck(:id)  if parts.include?('owner')
    ids << current_user.repos.pluck(:id)            if parts.include?('collaborator')
    ids << team_member_repo_ids                     if parts.include?('team_member')
    ids << current_user.all_admin_repos.pluck(:id)  if parts.include?('admin')
    Repo.where(id: ids.flatten.uniq)
  end

  # Repos the user can read under the namespaces of the teams they belong to.
  def team_member_repo_ids
    current_user.teams.flat_map do |team|
      Repos::ListService.new(current_user, team).base_scope.pluck(:id)
    rescue TeamPolicy::Scope::ScopeError
      []
    end
  end

  def filter_repos_by_visibility(repos, visibility)
    case visibility
    when 'public'   then repos.visibility_public
    when 'private'  then repos.visibility_private
    else repos
    end
  end

  def filter_repos_by_type(type)
    user = current_user
    case type
    when 'public'  then user.personal_repos.visibility_public
    when 'private' then user.personal_repos.visibility_private
    else user.personal_repos
    end
  end
end
