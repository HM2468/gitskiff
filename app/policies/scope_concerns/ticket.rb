module ScopeConcerns
  module Ticket
    extend ActiveSupport::Concern
    included do
      # A team ticket belongs to the team whether bound to a repository or not,
      # so a role that reads tickets lists all of them — the same rule as a
      # single ticket (TicketPolicy -> TeamPolicy#read_ticket!)
      def resolve_tickets
        return ::Ticket.none unless member_role && (member_role.read_ticket? || member_role.global_read_ticket?)

        @team.tickets.active
      end

      def resolve_my_tickets
        ticket_ids = @team.tickets.my_ticket_ids(user)
        if member_role && (member_role.read_ticket? || member_role.global_read_ticket?)
          @team.tickets.active.where(id: ticket_ids)
        else
          public_repo_ids = @team.repos.visibility_public.pluck(:id)
          @team.tickets.active.where(id: ticket_ids, repo_id: public_repo_ids)
        end
      end

      def resolve_repo_issues(repo)
        tickets = repo.issues.active
        return tickets if repo.visibility_public? || (member_role && member_role.global_read_ticket?)
        return ::Ticket.none unless member_role && member_role.read_ticket?
        tickets
      end

      def resolve_link_tickets(ticket, direction = '')
        tickets = ticket.link_tickets.active
        return tickets if member_role && member_role.global_read_ticket?
        return ::Ticket.none unless member_role && member_role.read_ticket?
        tickets
      end
    end
  end
end
