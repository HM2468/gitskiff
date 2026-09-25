# frozen_string_literal: true

# Repo issues: team tickets of the dedicated `repo_issue` type bound to one repo. Reuses the
# team Tickets::* services (scoped to the repo's team) and the team ticket
# views; this controller only pins the ticket type and repo_id and makes sure
# every ticket it touches belongs to @repo.
class RepoIssuesController < RepoResourceController
  before_action :authenticate_user!
  before_action :load_issue_team
  before_action :find_issue, except: %i[index new create]

  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :render_403

  LIST_FILTERS = %i[assignee_id priority state_id q page].freeze

  # GET /:namespace/:repo_path/issues
  def index
    return render :unavailable unless @team

    list_service = Tickets::DashboardListService.new(@team, current_user,
                                                     params.permit(*LIST_FILTERS).to_h.merge(repo_id: @repo.id))
    @tickets = list_service.call
    @ticket_tree = list_service.tree?
    @ticket_filter_options = Tickets::DashboardFilterOptionsService.new(@team, current_user).call
  end

  # GET /:namespace/:repo_path/issues/new
  def new
    return render_404 unless @team

    respond_to do |format|
      format.html do
        @selectable_sprints = selectable_sprints
        render 'team_tickets/new'
      end
      format.json do
        render json: Tickets::FormMetaService.new(@team, current_user, { type_name: TicketType::TICKET_TYPE_REPO_ISSUE })
                                             .call(issue_type&.id)
      end
    end
  end

  # POST /:namespace/:repo_path/issues
  def create
    return render_404 unless @team

    ticket_params = params[:ticket]&.permit(:title, :description, :state_id, :priority_id, :assignee_id,
                                            :parent_id, :sprint_id, collaborator_ids: []).to_h || {}
    # Sub-issues may only hang under an issue of the same repo.
    ticket_params.delete('parent_id') unless ticket_params['parent_id'].to_i.positive? &&
                                             @repo.issues.exists?(id: ticket_params['parent_id'])

    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: ticket_params.merge(field_set_id: issue_type&.id, repo_id: @repo.id),
      ticket_field_values: field_value_params,
      validate_values: true
    }).call

    respond_to do |format|
      if resp.success?
        ticket = resp.payload[:ticket]
        show_url = repo_issue_path(params[:namespace], params[:repo_path], ticket.id)
        format.json do
          render json: { message: I18n.t('tickets.form.created'), url: show_url,
                         ticket: { id: ticket.id, ident: ticket.ident, title: ticket.title } }
        end
        format.html { redirect_to show_url, notice: I18n.t('tickets.form.created') }
      else
        format.json { render json: { error: resp.message }, status: resp.http_status || 422 }
        format.html do
          redirect_to new_repo_issue_path(params[:namespace], params[:repo_path], parent_id: ticket_params['parent_id']),
                      alert: resp.message
        end
      end
    end
  end

  # GET /:namespace/:repo_path/issues/:id
  def show
    return render_403 unless can?(current_user, :read_ticket, @ticket)

    @ancestors = ticket_ancestors(@ticket)
    @custom_fields = TicketField.for_field_set(@ticket.field_set_id)
                                .where.not(field_key: [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ])
    @can_edit = can?(current_user, :modify_ticket_main, @ticket)
    @can_edit_members = can?(current_user, :modify_ticket, @ticket)
    @assignable_users = @ticket.can_assignee_users if @can_edit_members
    @selectable_sprints = selectable_sprints
    render 'team_tickets/show'
  end

  # GET /:namespace/:repo_path/issues/:id/children
  def children
    return render_403 unless can?(current_user, :read_ticket, @ticket)

    children = Tickets::ChildrenListService.new(@team, current_user, { parent_id: @ticket.id }).call
    render partial: 'teams/ticket_rows', locals: { tickets: children.where(repo_id: @repo.id) }
  end

  # PUT /:namespace/:repo_path/issues/:id
  def update
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @ticket.id,
      ticket: params[:ticket]&.permit(:title, :description, :state_id, :priority_id, :sprint_id) || {},
      ticket_field_values: field_value_params
    }).call

    respond_to do |format|
      format.json do
        if resp.success?
          ticket = resp.payload[:ticket]
          render json: { message: resp.message, ticket: { id: ticket.id, title: ticket.title, description: ticket.description } }
        else
          render json: { error: resp.message }, status: resp.http_status || 422
        end
      end
      format.html { redirect_with_response(resp) }
    end
  end

  # PUT /:namespace/:repo_path/issues/:id/assignee
  def update_assignee
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @ticket.id,
      ticket: { assignee_id: params.dig(:ticket, :assignee_id).presence || 0 }
    }).call
    render_membership_response(resp)
  end

  # PUT /:namespace/:repo_path/issues/:id/collaborators
  def update_collaborators
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @ticket.id,
      ticket: { collaborator_ids: Array(params.dig(:ticket, :collaborator_ids)) }
    }).call
    render_membership_response(resp)
  end

  # DELETE /:namespace/:repo_path/issues/:id
  # Repo issues have no recycle bin: delete is permanent (sub-issues cascade).
  def destroy
    resp = Tickets::DestroyService.new(@team, current_user, { id: @ticket.id, hard: true, skip_recycle_bin: true }).call
    redirect_with_response(resp)
  end

  private

  # Ticket services are team-scoped, so issues need a team repo with the
  # issue feature enabled. Personal repos get the "unavailable" page.
  def load_issue_team
    @team = @repo.team if @repo.team_scoped? && @repo.issue_enabled?
    return if @team || action_name == 'index'

    render_404
  end

  # The ticket services look tickets up by team; this pins them to @repo.
  def find_issue
    @ticket = @repo.issues.includes(:author, :assignee, :collaborators, :ticket_state, :ticket_field_values,
                                    :sprint, ticket_type: :ticket_fields).find_by(id: params[:id])
    render_404 unless @ticket
  end

  def issue_type
    @issue_type ||= TicketType.for_team(@team).find_by(type_name: TicketType::TICKET_TYPE_REPO_ISSUE)
  end

  def selectable_sprints
    @team.sprints.where.not(status: 'completed')
         .order(Arel.sql("status = 'active' DESC"), Arel.sql('start_date ASC NULLS LAST'))
  end

  def render_membership_response(resp)
    if resp.success?
      ticket = resp.payload[:ticket]
      render json: {
        message: resp.message,
        ticket: { id: ticket.id, assignee_id: ticket.assignee_id,
                  collaborator_ids: ticket.ticket_collaborators.pluck(:user_id) }
      }
    else
      render json: { error: resp.message }, status: resp.http_status || 422
    end
  end

  def redirect_with_response(resp)
    flash_key = resp.success? ? :notice : :alert
    redirect_to repo_issues_path(params[:namespace], params[:repo_path]), flash_key => resp.message
  end

  def ticket_ancestors(ticket)
    ancestors = []
    node = ticket.parent
    while node.present?
      ancestors.unshift(node)
      node = node.parent
    end
    ancestors
  end

  def field_value_params
    raw = params[:ticket_field_values]
    return [] unless raw.respond_to?(:to_unsafe_h)

    raw.to_unsafe_h.filter_map do |field_id, value|
      next if value.blank?

      { field_id: field_id.to_i, value: }
    end
  end
end
