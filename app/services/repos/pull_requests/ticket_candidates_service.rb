# frozen_string_literal: true

module Repos
  module PullRequests
    # Tickets offered by the "Linked tickets" dropdown of a pull request page
    # (the PR sidebar and the new-PR form): the repository's linkable tickets
    # (PullRequest.linkable_tickets_for) matching the search text — ident
    # prefix or title — with the finished ones (resolved / rejected) listed
    # after the open ones. A page is taken from the open tickets first and
    # the finished ones after them, so a short page always means the end.
    #
    #   Repos::PullRequests::TicketCandidatesService.new(repo, user, q:, page:, per_page:).call
    #   # => ServiceResponse, payload { tickets: [Ticket, ...] }
    class TicketCandidatesService < Service::Base
      include Pageable

      # Response body of the ticket candidates endpoint (the ticket_select
      # list shape); page_path builds each ticket's page URL.
      def self.json(tickets, page_path:)
        items = tickets.map do |ticket|
          {
            id:       ticket.id,
            ident:    ticket.ident,
            title:    ticket.display_title,
            phase:    ticket.phase,
            finished: TicketAttributes::FINISHED_PHASES.include?(ticket.phase),
            html_url: page_path.call(ticket)
          }
        end
        { items:, total: items.size }
      end

      def initialize(repo, current_user, params = {})
        @repo         = repo
        @current_user = current_user
        @params       = params
      end

      def call
        tickets = filtered_scope.limit(per_page).offset((page - 1) * per_page)
        tickets = tickets.includes(:ticket_state, :repo, :ticket_field_values, :ticket_type)

        success(payload: { tickets: })
      end

      private

      attr_reader :repo

      def filtered_scope
        scope = PullRequest.linkable_tickets_for(repo, current_user)
        query = params[:q].to_s.strip
        scope = scope.fuzzy_search(query) if query.present?
        # The ident is the type's key plus the number: sort by both columns
        scope.joins(:ticket_state, :ticket_type).order(Arel.sql(finished_last), 'ticket_types.ident_key ASC', 'tickets.ident_iid ASC')
      end

      # ORDER BY: open tickets (not_started / progressing) before the
      # finished ones, then by ident
      def finished_last
        phases = TicketAttributes::FINISHED_PHASES.map { |phase| ActiveRecord::Base.connection.quote(phase) }.join(', ')
        "(ticket_states.phase IN (#{phases}))"
      end
    end
  end
end
