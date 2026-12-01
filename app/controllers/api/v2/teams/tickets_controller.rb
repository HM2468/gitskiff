# frozen_string_literal: true

# Team tickets, looked up by ident. Same read rule as the Web (TeamPolicy
# ticket scope / can?(:read_ticket)); tickets the user cannot read, deleted
# tickets and unknown idents answer 404. Writes reuse Tickets::CreateService /
# UpdateService / DestroyService; update and delete are author-only and
# delete is permanent (see Api::V2::TicketWritable). Repo issues are created
# through the repo issue endpoints.
class Api::V2::Teams::TicketsController < Api::V2::BaseController
  include Api::V2::TeamScoped
  include Api::V2::TicketWritable

  requires_scope 'ticket:read'
  requires_scope 'ticket:write', only: %i[create update destroy]

  # recycle_bin is left out: deleted tickets are not exposed
  SUBS         = %w[all my_tickets assigned created].freeze
  LIST_FILTERS = %i[ticket_type_id assignee_id priority state_id q repo_id page per_page].freeze
  LIST_INCLUDES = [
    :author, :ticket_state, :repo, :assignee, :ticket_field_values,
    { ticket_type: :ticket_fields }
  ].freeze
  DETAIL_INCLUDES = [
    :author, :assignee, :collaborators, :labels, :ticket_state, :sprint, :repo, :team,
    { ticket_field_values: :ticket_field, ticket_type: %i[ticket_fields ticket_priorities] }
  ].freeze

  # Inactive or role-less members fail inside the ticket policy scope
  rescue_from TeamPolicy::Scope::ScopeError, Pundit::OutOfTeam, Pundit::UnActiveMemberError, with: :not_found

  before_action :load_ticket, only: %i[show children update destroy]
  before_action -> { authorize_ticket_author!(@ticket) }, only: %i[update destroy]

  # GET /api/v2/teams/:team_namespace/tickets
  def index
    return invalid_enum(:sub, SUBS) if params[:sub].present? && SUBS.exclude?(params[:sub])

    tickets = Tickets::DashboardListService.new(@team, current_user, list_params).call
    render_collection(tickets.includes(*LIST_INCLUDES), as: :ticket)
  end

  # GET /api/v2/teams/:team_namespace/tickets/:ident
  def show
    render_resource(@ticket, as: :ticket, with_traits: :detail)
  end

  # GET /api/v2/teams/:team_namespace/tickets/:ident/children
  def children
    tickets = Tickets::ChildrenListService.new(@team, current_user, { parent_id: @ticket.id }).call
    render_collection(tickets.includes(*LIST_INCLUDES), as: :ticket)
  end

  # POST /api/v2/teams/:team_namespace/tickets
  def create
    return validation_failed('title is required', { title: [ 'is missing' ] }) if params[:title].blank?

    type = TicketType.for_team(@team).where(visible: true)
                     .where.not(type_name: TicketType::TICKET_TYPE_REPO_ISSUE).find_by(id: params[:ticket_type_id])
    return validation_failed('ticket_type_id is not a ticket type of the team', { ticket_type_id: [ 'is invalid' ] }) unless type

    resp = Tickets::CreateService.new(@team, current_user, {
      ticket: ticket_attrs(type).merge(field_set_id: type.id),
      ticket_field_values: field_value_params(type),
      validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    ticket = find_ticket(resp.payload[:ticket].ident)
    render_created(ticket, as: :ticket, with_traits: :detail,
                           location: api_v2_team_ticket_url(params[:team_namespace], ticket.ident))
  end

  # PATCH /api/v2/teams/:team_namespace/tickets/:ident
  def update
    if params.key?(:title) && params[:title].blank?
      return validation_failed('title cannot be blank', { title: [ 'is blank' ] })
    end

    resp = Tickets::UpdateService.new(@team, current_user, {
      id: @ticket.id,
      ticket: ticket_attrs(@ticket.ticket_type),
      ticket_field_values: field_value_params(@ticket.ticket_type),
      validate_values: true
    }).call
    return render_service_error(resp) unless resp.success?

    render_resource(find_ticket(@ticket.ident), as: :ticket, with_traits: :detail)
  end

  # DELETE /api/v2/teams/:team_namespace/tickets/:ident
  # Permanent, sub-tickets included; the Web delete goes to the recycle bin
  def destroy
    destroy_ticket(@ticket)
  end

  private

  def list_params
    params.permit(*LIST_FILTERS).to_h.merge(sub: params[:sub].presence || 'all')
  end

  def load_ticket
    @ticket = find_ticket(params[:ident])
    not_found unless @ticket && can?(current_user, :read_ticket, @ticket)
  end

  def find_ticket(ident)
    @team.tickets.active.includes(*DETAIL_INCLUDES).find_by_team_ident(@team, ident)
  end

  # Team tickets need no extra ticket service params (see Api::V2::TicketWritable)
  def ticket_service_params(extra = {}) = extra

  # Sub-tickets hang under a team ticket that is not a repo issue
  def ticket_parent_scope
    @team.tickets.active.where(repo_id: 0)
  end
end
