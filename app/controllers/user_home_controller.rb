# frozen_string_literal: true

class UserHomeController < ApplicationController
  include UserHomeNamespace

  before_action { @sidebar_tab = action_name }
  helper_method :home_list_path

  def teams
    @sub = params[:sub].presence_in(%w[owner member]) || 'all'
    @teams = case @sub
             when 'owner'  then current_user.teams.where(owner_id: current_user.id)
             when 'member' then current_user.teams.where.not(owner_id: current_user.id)
             else               current_user.teams
             end
    @teams = @teams.reorder(updated_at: :desc).page(page_param).per(per_page_param)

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
    # For the list header's Visibility / Status dropdowns
    @repo_counts = Repos::OverviewService.new(service.base_scope).counts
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

  # API v2 docs: an overview tab (auth, errors, pagination) plus one
  # Swagger UI tab per OpenAPI tag
  def api_docs
    doc = OpenapiDocument.fetch('v2')
    @api_tags = doc['tags'].map { |tag| tag['name'] }
    @api_tag = @api_tags.find { |name| name.parameterize == params[:tag] }
    @api_spec = api_spec_for_tag(doc, @api_tag) if @api_tag
  end

  # One page of the user manual (Manual), its landing page by default. The
  # repository roles page takes the repository kind (team, or personal with
  # its issues) and a role to highlight — the links from a repository pass
  # the viewer's own
  def manual
    @manual_page = Manual.find(params[:doc].presence || Manual.default[:key])
    return render_404 unless @manual_page

    @repo_kind = params[:repo] == 'personal' ? 'personal' : 'team'
    @highlight_role = params[:role] if RepoRoleMatrix.columns.any? { |key, _| key == params[:role] }
  end

  private

  def home_list_params(*keys) = params.permit(*keys).to_h.symbolize_keys

  # Current list URL with some filters changed (nil drops one); the page resets
  def home_list_path(**changes)
    query = @filters.merge(changes).compact_blank
    query.empty? ? request.path : "#{request.path}?#{query.to_query}"
  end

  # Keeps only the operations of one tag; components stay whole so every $ref resolves
  def api_spec_for_tag(doc, tag)
    paths = doc['paths'].filter_map do |path, item|
      ops = item.select { |_, op| op.is_a?(Hash) && op['tags']&.include?(tag) }
      [ path, ops ] if ops.any?
    end
    doc.merge('paths' => paths.to_h,
              'tags' => doc['tags'].select { |t| t['name'] == tag },
              'servers' => [ { 'url' => "#{request.base_url}/api/v2" } ])
  end
end
