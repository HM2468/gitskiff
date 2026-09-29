# frozen_string_literal: true

# Read-only team tickets, looked up by ident. Same read rule as the Web
# (TeamPolicy ticket scope / can?(:read_ticket)); tickets the user cannot
# read, deleted tickets and unknown idents answer 404.
class Api::V2::Teams::TicketsController < Api::V2::BaseController
  include Api::V2::TeamScoped

  requires_scope 'ticket:read'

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

  before_action :load_ticket, only: %i[show children]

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

  private

  def list_params
    params.permit(*LIST_FILTERS).to_h.merge(sub: params[:sub].presence || 'all')
  end

  def load_ticket
    @ticket = @team.tickets.active.includes(*DETAIL_INCLUDES).find_by(ident: params[:ident])
    not_found unless @ticket && can?(current_user, :read_ticket, @ticket)
  end
end
