# frozen_string_literal: true

class Users::HomeController < ApplicationController
  include UserHomeNamespace

  before_action { @sidebar_tab = action_name }
  helper_method :home_list_path

  def teams
    @sidebar_tab = 'workspaces'
    @workspace_query = params[:q].to_s.strip
    teams = current_user.teams
    @show_personal_workspace = true
    if @workspace_query.present?
      name = "%#{Team.sanitize_sql_like(@workspace_query)}%"
      path = "%#{Team.sanitize_sql_like(@workspace_query.delete_prefix('/'))}%"
      teams = teams.where('teams.name ILIKE :name OR teams.complete_path ILIKE :path OR teams.path ILIKE :path', name:, path:)
      @show_personal_workspace = current_user.name.to_s.downcase.include?(@workspace_query.downcase) ||
                                 "/#{current_user.username}".downcase.include?(@workspace_query.downcase)
    end
    @teams = teams.reorder(updated_at: :desc).page(page_param).per(per_page_param)
    @workspace_team_count = @workspace_query.present? ? current_user.teams.count : @teams.total_count if @show_personal_workspace

    # The cards show each team's member count and the viewer's own role in
    # it: one grouped count and one membership lookup for the whole page
    team_ids         = @teams.map(&:id)
    @member_counts   = TeamMember.where(team_id: team_ids).group(:team_id).count
    @my_memberships  = current_user.team_members.where(team_id: team_ids).includes(:team_role).index_by(&:team_id)
  end

  def repos
    service = Repos::ListService.new(current_user, nil, params)
    @repos = service.call
    @push_sparklines = AccessLog.push_sparklines(@repos.map(&:id))
  end

  # PRs I created / am asked to review — same list as GET /api/v2/user/pull_requests
  def pull_requests
    @filters = home_list_params(:scope, :status, :search, :sort)
    service = ::Users::PullRequestsService.new(current_user, @filters)
    return render_404 unless service.valid_scope? && service.valid_status?

    @scope, @status = service.scope, service.status
    @pull_requests = service.call(with_counts: true)
                            .includes(:author, :labels, :reviewer_users, repo: :namespace)
                            .page(page_param).per(per_page_param)
    @counts = service.counts
  end

  # Tickets I created / collaborate on (assignee or collaborator), across all
  # teams and repos — same list as GET /api/v2/user/tickets
  TICKET_SCOPES   = %w[created collaborating].freeze
  # status tab => state phases
  TICKET_STATUSES = { 'unfinished' => TicketAttributes::UNFINISHED_PHASES, 'finished' => TicketAttributes::FINISHED_PHASES,
                      'all' => [] }.freeze

  def tickets
    @filters = home_list_params(:scope, :status, :search, :sort)
    @scope  = @filters[:scope].presence || TICKET_SCOPES.first
    @status = @filters[:status].presence || TICKET_STATUSES.keys.first
    return render_404 unless TICKET_SCOPES.include?(@scope) && TICKET_STATUSES.key?(@status)

    service = ::Users::TicketsService.new(current_user, @filters.merge(scope: @scope, state: TICKET_STATUSES[@status].join(','),
                                                                       time_zone: viewer_time_zone))
    @tickets = service.call(with_counts: true)
                      .includes(:author, :assignee, :ticket_state, :ticket_type, :team, repo: :namespace)
                      .page(page_param).per(per_page_param)
    @status_counts = TICKET_STATUSES.transform_values do |phases|
      phases.empty? ? service.counts.values.sum : service.counts.values_at(*phases).sum
    end
  end

  def settings
    redirect_to profile_account_path(namespace: current_user.username)
  end

  private

  def home_list_params(*keys) = params.permit(*keys).to_h.symbolize_keys

  # Current list URL with some filters changed (nil drops one); the page resets
  def home_list_path(**changes)
    query = @filters.merge(changes).compact_blank
    query.empty? ? request.path : "#{request.path}?#{query.to_query}"
  end
end
