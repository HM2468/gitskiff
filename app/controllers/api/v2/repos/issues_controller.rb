# frozen_string_literal: true

# Repo issues: team tickets of the `repo_issue` type bound to one repo, looked
# up by ident. Same rules and services as the Web RepoIssuesController: the
# repo must belong to a team with issues enabled (404 otherwise), the list
# needs team ticket access (403) and each issue can?(:read_ticket) (404).
# Writes reuse Tickets::CreateService / UpdateService / DestroyService; delete
# is permanent (repo issues have no recycle bin). Author-only writes: see
# Api::V2::TicketWritable.
class Api::V2::Repos::IssuesController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::Repos::IssueScoped
  include Api::V2::TicketWritable

  requires_scope 'ticket:read'
  requires_scope 'ticket:write', only: %i[create update destroy]

  LIST_FILTERS = %i[assignee_id priority state_id q page per_page].freeze

  before_action :load_issue_team
  before_action :load_issue, only: %i[show update destroy children]
  before_action -> { authorize_ticket_author!(@issue) }, only: %i[update destroy]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues
  def index
    list_params = params.permit(*LIST_FILTERS).to_h.merge(repo_id: @repo.id)
    tickets = Tickets::DashboardListService.new(@team, current_user, list_params).call
    render_collection(tickets.includes(*Api::V2::Teams::TicketsController::LIST_INCLUDES), as: :ticket)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  def show
    render_resource(@issue, as: :ticket, with_traits: :detail)
  end

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/children
  def children
    tickets = Tickets::ChildrenListService.new(@team, current_user, { parent_id: @issue.id }).call
    render_collection(tickets.where(repo_id: @repo.id).includes(*Api::V2::Teams::TicketsController::LIST_INCLUDES),
                      as: :ticket)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/issues
  def create
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?

    type = issue_type
    attrs = ticket_attrs(type).merge(field_set_id: type&.id, repo_id: @repo.id)
    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: attrs, ticket_field_values: field_value_params(type), validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    issue = find_issue(resp.payload[:ticket].ident)
    render_created(issue, as: :ticket, with_traits: :detail,
                          location: api_v2_repo_issue_url(params[:namespace_path], params[:repo_path], issue.ident))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  def update
    if params.key?(:title) && params[:title].blank?
      return validation_failed('title cannot be blank', { title: [ 'is blank' ] })
    end

    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @issue.id,
      ticket: ticket_attrs(@issue.ticket_type),
      ticket_field_values: field_value_params(@issue.ticket_type),
      validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    render_resource(find_issue(@issue.ident), as: :ticket, with_traits: :detail)
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident
  # Permanent, sub-issues included (same as the Web delete)
  def destroy
    destroy_ticket(@issue)
  end

  private

  def issue_type
    @issue_type ||= TicketType.for_team(@team).find_by(type_name: TicketType::TICKET_TYPE_REPO_ISSUE)
  end

  # Sub-issues hang under an issue of the same repo
  def ticket_parent_scope
    @repo.issues.active
  end
end
