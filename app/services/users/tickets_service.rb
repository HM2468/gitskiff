# frozen_string_literal: true

module Users
  # Tickets related to a user across all their teams and repos — the user home
  # tickets page and GET /api/v2/user/tickets. Returns the filtered relation
  # (unpaginated); callers paginate and render.
  class TicketsService < Service::Base
    # scope param => Tickets::ListService scope
    SCOPES = {
      'involved'      => 'involving-me',
      'created'       => 'created-by-me',
      'assigned'      => 'assigned-to-me',
      'collaborating' => 'collaborating-with-me'
    }.freeze
    FILTER_KEYS = %i[search state sort repo_type repo_id].freeze

    # Per-phase totals before the state filter; set by call(with_counts: true)
    attr_reader :counts

    def initialize(current_user, params = {})
      @current_user = current_user
      @params = params
    end

    def scope = params[:scope].presence || 'involved'

    def valid_scope? = SCOPES.key?(scope)

    # namespace: optional Namespace to narrow the list to (see #namespace_condition)
    def call(with_counts: false, namespace: nil)
      @namespace = namespace
      list_params = params.slice(*FILTER_KEYS).merge(scope: SCOPES.fetch(scope), time_zone: params[:time_zone])
      tickets = ::Tickets::ListService.new(current_user, list_params).user_tickets
      tickets = tickets.where(tickets: namespace_condition) if @namespace
      @counts = phase_counts(tickets) if with_counts
      tickets
    end

    private

    # A team namespace keeps its tickets, a user namespace the issues of its repos
    def namespace_condition
      @namespace.team? ? { team_id: @namespace.team.id } : { repo_id: Repo.in_namespace(@namespace).select(:id) }
    end

    def phase_counts(tickets)
      counts = tickets.unscope(where: :state_id).unscope(:offset, :order)
                      .joins(:ticket_state).group('ticket_states.phase').count
      TicketAttributes::STATE_PHASES.index_with { |phase| counts[phase].to_i }
    end
  end
end
