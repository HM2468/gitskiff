# frozen_string_literal: true

module Tickets
  # Tickets list for the team dashboard, scoped by the sidebar sub-filter
  # (All / My Tickets / Assigned to Me / Created by Me / Recycle Bin).
  #
  class DashboardListService < Service::TeamBase
    include Pageable
    include PersonalRepoSupport

    SUB_SCOPES = %w[all my_tickets assigned created recycle_bin].freeze
    INCLUDES = [
      :ticket_state, :repo, :assignee, :collaborators,
      ticket_type: [ :ticket_priorities, :ticket_states ]
    ].freeze

    # params[:sub] - one of SUB_SCOPES, defaults to 'all'
    # Only the 'all' sub-filter shows the tree (top-level tickets, with
    # sub-tickets fetched on demand by Tickets::ChildrenListService when a
    # row is expanded). Every other sub-filter (My Tickets, Assigned to Me,
    # Created by Me, Recycle Bin) can match a child ticket without matching
    # its parent — e.g. a ticket assigned to me whose parent isn't — so the
    # tree structure would be broken there; those render as a flat list of
    # whatever matched, parent_id included or not.
    def call
      tickets = scoped_by_sub
      tickets = filter(tickets)
      tickets = tickets.where(parent_id: 0) if tree?
      tickets = tickets.includes(*INCLUDES)
      # tickets = sort(tickets)     # TODO: params[:sort] / params[:direction]
      tickets.page(page).per(per_page)
    end

    # Filtering turns the All Tickets tree into a flat result set. Otherwise
    # a matching child whose parent does not match would be hidden.
    def tree?
      sub == 'all' && !filters_active?
    end

    private

    def sub
      SUB_SCOPES.include?(params[:sub].to_s) ? params[:sub].to_s : 'all'
    end

    def filters_active?
      params[:ticket_type_id].present? || params[:assignee_id].present? || params[:priority].present? ||
        params[:state_id].present? || params[:q].present?
    end

    def filter(tickets)
      tickets = filter_ticket_type(tickets)
      tickets = filter_assignee(tickets)
      tickets = filter_priority(tickets)
      tickets = filter_state(tickets)
      filter_title(tickets)
    end

    def filter_ticket_type(tickets)
      id = positive_integer(params[:ticket_type_id])
      id ? tickets.where(field_set_id: id) : tickets
    end

    def filter_assignee(tickets)
      value = params[:assignee_id].to_s
      return tickets if value.blank?
      return tickets.where(assignee_id: [ nil, 0 ]) if value == 'unassigned'

      id = positive_integer(value)
      id ? tickets.where(assignee_id: id) : tickets
    end

    # Priority is stored as a level on Ticket, so the selected set must be
    # part of the filter value to distinguish equal levels in different sets.
    def filter_priority(tickets)
      match = params[:priority].to_s.match(/\A(\d+):(\d+)\z/)
      return tickets unless match

      set_id, level = match.captures.map(&:to_i)
      tickets.joins(:ticket_type)
             .where(ticket_types: { ticket_priority_set_id: set_id }, priority_id: level)
    end

    def filter_state(tickets)
      id = positive_integer(params[:state_id])
      id ? tickets.where(state_id: id) : tickets
    end

    # q dispatch: English full-text over title + description (team tickets,
    # via the ticket_searches snapshot, relevance-ordered); identifier-shaped
    # input matches idents and titles; CJK and stop-word-only input fall back
    # to the title substring the list always had. Personal-repo issues have
    # no search snapshot (team_id 0), so they always take the substring path.
    def filter_title(tickets)
      query = Search::Query.new(params[:q].to_s.strip, ticket: true)
      return tickets if query.mode == :none

      case query.mode
      when :fulltext
        if personal_repo?
          title_substring(tickets, query.text)
        else
          Search::Tickets::FullTextService.new(team:).apply(tickets, query)
        end
      when :ident
        tickets.fuzzy_search(query.text)
      else
        title_substring(tickets, query.text)
      end
    end

    def title_substring(tickets, text)
      escaped = ActiveRecord::Base.sanitize_sql_like(text.downcase)
      tickets.joins_title.where('LOWER(fv_title.value_text) LIKE ?', "%#{escaped}%")
    end

    def positive_integer(value)
      integer = Integer(value, exception: false)
      integer if integer&.positive?
    end

    # Permission-filtered base scope, shared by every sub-filter below.
    def base_scope
      return TeamPolicy::Scope.new(current_user, team).resolve_tickets unless personal_repo?

      can?(current_user, :read_ticket, personal_repo) ? ticket_scope.active : Ticket.none
    end

    # params[:repo_id] narrows the list to one repo's issues.
    def scoped_by_sub
      scope = scoped_by_sub_filter
      params[:repo_id].present? ? scope.where(repo_id: params[:repo_id]) : scope
    end

    def scoped_by_sub_filter
      case sub
      when 'recycle_bin' then ticket_scope.deleted.order(deleted_at: :desc)
      when 'my_tickets'  then base_scope.cared(current_user).order(updated_at: :desc)
      when 'assigned'    then base_scope.assigned(current_user).order(updated_at: :desc)
      when 'created'     then base_scope.authored(current_user).order(updated_at: :desc)
      else                    base_scope.order(updated_at: :desc)
      end
    end
  end
end
