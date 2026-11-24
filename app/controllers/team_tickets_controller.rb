# frozen_string_literal: true

class TeamTicketsController < ApplicationController
  before_action :authenticate_user!

  include TeamScoped

  before_action { @sidebar_tab = 'tickets' }

  # GET /:namespace/home/tickets
  def index
    @sub = params[:sub].presence || 'all'
    list_service = Tickets::DashboardListService.new(@team, current_user, params.merge(time_zone: viewer_time_zone))
    @tickets = list_service.call
    @ticket_tree = list_service.tree?
    @ticket_filter_options = Tickets::DashboardFilterOptionsService.new(@team, current_user).call
    @ticket_state_counts = @tickets.unscope(:order, :limit, :offset).joins(:ticket_state).group('ticket_states.phase').count
    @ticket_highlights = ticket_headlines(@team, @tickets)
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  # GET /:namespace/tickets/new
  # Full-page ticket form for HTML; form metadata for its dynamic fields when
  # requested as JSON by the ticket-form controller.
  def new
    @sub = 'all'
    respond_to do |format|
      format.html do
        @selectable_sprints = @team.sprints.where.not(status: 'completed')
                                   .order(Arel.sql("status = 'active' DESC"), Arel.sql('start_date ASC NULLS LAST'))
      end
      format.json { render json: Tickets::FormMetaService.new(@team, current_user).call(params[:field_set_id]) }
    end
  end

  # GET /:namespace/tickets/:id/children
  # Direct children of one ticket, rendered as table rows for the dashboard
  # list's expand-to-reveal toggle. Only fetched when a row's expand arrow
  # is clicked — DashboardListService's top-level query never includes them.
  def children
    parent = @team.tickets.find_by(id: params[:id])
    return render_404 if parent.blank?
    return render_403 unless can?(current_user, :read_ticket, parent)

    children = Tickets::ChildrenListService.new(@team, current_user, { parent_id: parent.id }).call

    render partial: 'teams/ticket_rows', locals: { tickets: children }
  rescue TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError
    render_403
  end

  # GET /:namespace/tickets/:id
  def show
    @ticket = @team.tickets.includes(:author, :assignee, :collaborators, :ticket_state, :ticket_field_values,
                                      :sprint, ticket_type: :ticket_fields).find_by(id: params[:id])
    return render_404 if @ticket.blank?
    return render_403 unless can?(current_user, :read_ticket, @ticket)

    @ancestors = ticket_ancestors(@ticket)
    @search_mark = ticket_search_mark(@ticket)
    @custom_fields = TicketField.for_field_set(@ticket.field_set_id)
                                .where.not(field_key: [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ])
    @can_edit = can?(current_user, :modify_ticket_main, @ticket)
    @can_edit_members = can?(current_user, :modify_ticket, @ticket)
    @assignable_users = @ticket.can_assignee_users if @can_edit_members
    @selectable_sprints = @team.sprints.where.not(status: 'completed')
                               .order(Arel.sql("status = 'active' DESC"), Arel.sql('start_date ASC NULLS LAST'))
  end

  # PUT /:namespace/tickets/:id
  # Used by the show page's inline state/priority switchers and inline edit form.
  def update
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: params[:id],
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
      format.html { redirect_with_response(resp, sub: 'all') }
    end
  end

  # PUT /:namespace/tickets/:id/assignee
  # Sets (or clears, with a blank assignee_id) the ticket's single assignee.
  def update_assignee
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: params[:id],
      ticket: { assignee_id: params.dig(:ticket, :assignee_id).presence || 0 }
    }).call

    render_membership_response(resp)
  end

  # PUT /:namespace/tickets/:id/collaborators
  # Replaces the ticket's full collaborator set.
  def update_collaborators
    resp = Tickets::UpdateService.new(@team, current_user, {
      id: params[:id],
      ticket: { collaborator_ids: Array(params.dig(:ticket, :collaborator_ids)) }
    }).call

    render_membership_response(resp)
  end

  # POST /:namespace/tickets
  def create
    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: params[:ticket]&.permit(:title, :description, :field_set_id, :state_id,
                                      :priority_id, :assignee_id, :parent_id, :repo_id,
                                      :sprint_id, collaborator_ids: []),
      ticket_field_values: field_value_params,
      validate_values: true,
      time_zone: viewer_time_zone
    }).call

    respond_to do |format|
      if resp.success?
        ticket = resp.payload[:ticket]
        show_url = team_ticket_show_path(team_path, ticket.id)
        format.json do
          render json: {
            message: I18n.t('tickets.form.created'),
            url: show_url,
            ticket: { id: ticket.id, ident: ticket.ident, title: ticket.title }
          }
        end
        format.html { redirect_to show_url, notice: I18n.t('tickets.form.created') }
      else
        format.json { render json: { error: resp.message }, status: resp.http_status || 422 }
        format.html do
          redirect_to new_team_tickets_path(team_path, parent_id: params.dig(:ticket, :parent_id)),
                      alert: resp.message
        end
      end
    end
  end

  # DELETE /:namespace/tickets/:id/recycle_bin
  # Soft delete: moves an active ticket into the team recycle bin.
  def move_to_recycle_bin
    resp = Tickets::DestroyService.new(@team, current_user, { id: params[:id], hard: false }).call
    redirect_with_response(resp, sub: 'all')
  end

  # DELETE /:namespace/tickets/:id
  # Hard delete: permanently destroys a ticket already in the recycle bin.
  # Tickets::DestroyService silently falls back to a soft delete if the
  # ticket isn't already there — this action is only reachable from the
  # recycle bin UI, so that fallback never triggers in practice.
  def destroy
    resp = Tickets::DestroyService.new(@team, current_user, { id: params[:id], hard: true }).call
    redirect_with_response(resp, sub: 'recycle_bin')
  end

  # PUT /:namespace/tickets/:id/recover
  # Restores a ticket out of the recycle bin, along with any ancestors and
  # descendants still in the recycle bin — see Tickets::RestoreService.
  def recover
    resp = Tickets::RestoreService.new(@team, current_user, { id: params[:id] }).call
    redirect_with_response(resp, sub: 'recycle_bin')
  end

  private

  def render_membership_response(resp)
    if resp.success?
      ticket = resp.payload[:ticket]
      render json: {
        message: resp.message,
        ticket: {
          id: ticket.id,
          assignee_id: ticket.assignee_id,
          collaborator_ids: ticket.ticket_collaborators.pluck(:user_id)
        }
      }
    else
      render json: { error: resp.message }, status: resp.http_status || 422
    end
  end

  def redirect_with_response(resp, sub:)
    if resp.success?
      redirect_to team_home_tickets_path(team_path, sub:), notice: resp.message
    else
      redirect_to team_home_tickets_path(team_path, sub:), alert: resp.message
    end
  end

  def team_path
    @team.complete_path.presence || @team.path
  end

  # Walks parent_id up to the root, closest ancestor last, for the breadcrumb.
  def ticket_ancestors(ticket)
    ancestors = []
    node = ticket.parent
    while node.present?
      ancestors.unshift(node)
      node = node.parent
    end
    ancestors
  end

  # Converts the form's `ticket_field_values[<field_id>]` hash into the
  # [{ field_id:, value: }] array the service layer expects. Field membership
  # and value types are validated by Tickets::CreateService, so raw access is
  # safe here.
  def field_value_params
    raw = params[:ticket_field_values]
    return [] unless raw.respond_to?(:to_unsafe_h)

    raw.to_unsafe_h.filter_map do |field_id, value|
      next if value.blank?

      { field_id: field_id.to_i, value: }
    end
  end
end
