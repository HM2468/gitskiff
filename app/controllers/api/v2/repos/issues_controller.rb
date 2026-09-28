# frozen_string_literal: true

# Read-only repo issues: team tickets of the `repo_issue` type bound to one
# repo, looked up by ident. Same rules as the Web RepoIssuesController: the
# repo must belong to a team with issues enabled (404 otherwise), the list
# needs team ticket access (403) and each issue can?(:read_ticket) (404).
class Api::V2::Repos::IssuesController < Api::V2::BaseController
  include Api::V2::RepoScoped

  requires_scope 'ticket:read'

  LIST_FILTERS = %i[assignee_id priority state_id q page per_page].freeze

  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :forbidden

  before_action :load_issue_team

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues
  def index
    list_params = params.permit(*LIST_FILTERS).to_h.merge(repo_id: @repo.id)
    tickets = Tickets::DashboardListService.new(@team, current_user, list_params).call
    render_collection(tickets.includes(*Api::V2::Teams::TicketsController::LIST_INCLUDES), as: :ticket)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  def show
    ticket = @repo.issues.active.includes(*Api::V2::Teams::TicketsController::DETAIL_INCLUDES)
                  .find_by(ident: params[:ident])
    return not_found unless ticket && can?(current_user, :read_ticket, ticket)

    render_resource(ticket, as: :ticket, with_traits: :detail)
  end

  private

  def load_issue_team
    @team = @repo.team if @repo.team_scoped? && @repo.issue_enabled?
    not_found unless @team
  end
end
