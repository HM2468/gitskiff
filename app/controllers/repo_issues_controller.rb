# frozen_string_literal: true

# The repository's ticket tab. A personal repository owns its issues (the
# global `repo_issue` type, flat; Tickets::PersonalRepoSupport): this
# controller lists, creates, shows and edits them with the team Tickets::*
# services and views. A team repository's tab (/tickets) only lists the team
# tickets bound to it: new and show redirect to the team ticket pages, the
# other actions do not exist for it.
class RepoIssuesController < RepoResourceController
  before_action :authenticate_user!
  before_action :ensure_issue_enabled
  before_action :redirect_team_repo, only: %i[new show]
  before_action :personal_repo_only!, except: %i[index new show]
  before_action :find_issue, except: %i[index new create]

  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :render_403

  LIST_FILTERS = %i[assignee_id priority state_id q page].freeze

  # GET /:namespace/:repo_path/issues (personal) · /:namespace/:repo_path/tickets (team)
  def index
    return redirect_to(tab_path(request.query_parameters)) if @repo.team_scoped? != params[:tickets_tab].present?

    list_service = Tickets::DashboardListService.new(issue_team, current_user,
                                                     service_params(params.permit(*LIST_FILTERS).to_h.merge(repo_id: @repo.id)))
    @tickets = list_service.call
    # A flat list: personal issues have no sub-issues, and a bound team
    # ticket's parent may be bound elsewhere
    @ticket_tree = false
    @ticket_filter_options = Tickets::DashboardFilterOptionsService.new(issue_team, current_user, service_params).call
    @ticket_highlights = ticket_headlines(issue_team, @tickets)
  end

  # GET /:namespace/:repo_path/issues/new
  def new
    respond_to do |format|
      format.html do
        @selectable_sprints = selectable_sprints
        # The issue type is pinned server-side (create ignores the choice)
        @ticket_type_locked = true
        render 'team_tickets/new'
      end
      format.json do
        render json: Tickets::FormMetaService.new(issue_team, current_user, service_params(type_name: issue_type&.type_name))
                                             .call(issue_type&.id)
      end
    end
  end

  # POST /:namespace/:repo_path/issues
  def create
    # Repo issues are always root-level: no parent_id
    ticket_params = params[:ticket]&.permit(:title, :description, :state_id, :priority_id, :assignee_id,
                                            :sprint_id, collaborator_ids: []).to_h || {}

    resp = Tickets::CreateService.new(issue_team, current_user, service_params(
      ticket: ticket_params.merge(field_set_id: issue_type&.id, repo_id: @repo.id),
      ticket_field_values: field_value_params,
      validate_values: true
    )).call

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
          redirect_to new_repo_issue_path(params[:namespace], params[:repo_path]), alert: resp.message
        end
      end
    end
  end

  # GET /:namespace/:repo_path/issues/:id
  def show
    return render_403 unless can?(current_user, :read_ticket, @ticket)

    @ancestors = []
    @search_mark = ticket_search_mark(@ticket)
    @custom_fields = TicketField.for_field_set(@ticket.field_set_id)
                                .where.not(field_key: [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ])
    @can_edit = can?(current_user, :modify_ticket_main, @ticket)
    @can_edit_members = can?(current_user, :modify_ticket, @ticket)
    @assignable_users = @ticket.can_assignee_users if @can_edit_members
    @selectable_sprints = selectable_sprints
    @linked_pull_requests, @private_pr_count = helpers.linked_pull_requests_for(@ticket, current_user)
    render 'team_tickets/show'
  end

  # PUT /:namespace/:repo_path/issues/:id
  def update
    resp = Tickets::UpdateService.new(issue_team, current_user, service_params(
      id: @ticket.id,
      ticket: params[:ticket]&.permit(:title, :description, :state_id, :priority_id, :sprint_id) || {},
      ticket_field_values: field_value_params
    )).call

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
    resp = Tickets::UpdateService.new(issue_team, current_user, service_params(
      id: @ticket.id,
      ticket: { assignee_id: params.dig(:ticket, :assignee_id).presence || 0 }
    )).call
    render_membership_response(resp)
  end

  # PUT /:namespace/:repo_path/issues/:id/collaborators
  def update_collaborators
    resp = Tickets::UpdateService.new(issue_team, current_user, service_params(
      id: @ticket.id,
      ticket: { collaborator_ids: Array(params.dig(:ticket, :collaborator_ids)) }
    )).call
    render_membership_response(resp)
  end

  # DELETE /:namespace/:repo_path/issues/:id
  # Repo issues have no recycle bin: delete is permanent.
  def destroy
    resp = Tickets::DestroyService.new(issue_team, current_user,
                                       service_params(id: @ticket.id, hard: true, skip_recycle_bin: true)).call
    redirect_with_response(resp)
  end

  private

  # A team repository's ticket pages are the team's: a new one comes bound
  # to the repository
  def redirect_team_repo
    return unless @team

    team = @team.complete_path.presence || @team.path
    redirect_to(action_name == 'new' ? new_team_tickets_path(team, repo_id: @repo.id) : team_ticket_show_path(team, params[:id]))
  end

  def personal_repo_only!
    render_404 if @team
  end

  def tab_path(query = {})
    route = @repo.team_scoped? ? :repo_tickets_path : :repo_issues_path
    public_send(route, params[:namespace], params[:repo_path], query)
  end

  # Repos with the issue feature disabled get the "unavailable" page.
  def ensure_issue_enabled
    @team = @repo.team if @repo.team_scoped?
    return if @repo.issue_enabled?

    action_name == 'index' ? render(:unavailable) : render_404
  end

  # The ticket services run for the repo's team, or NullTeam + the repo
  # (service_params) for a personal repo.
  def issue_team
    @team || NullTeam::INSTANCE
  end

  def service_params(extra = {})
    extra.merge(repo: @repo)
  end

  # The ticket services look tickets up by team; this pins them to @repo.
  def find_issue
    @ticket = @repo.issues.includes(:author, :assignee, :collaborators, :ticket_state, :ticket_field_values,
                                    :sprint, ticket_type: :ticket_fields).find_by(id: params[:id])
    render_404 unless @ticket
  end

  def issue_type
    @issue_type ||= TicketType.personal_repo_issue.first
  end

  # nil for personal repos, which have no sprints (the views hide the picker)
  def selectable_sprints
    return unless @team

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
    redirect_to tab_path, flash_key => resp.message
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
