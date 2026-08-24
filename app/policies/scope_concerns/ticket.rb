module ScopeConcerns
  module Ticket
    extend ActiveSupport::Concern
    included do
      def resolve_tickets
        team_tickets = @team.tickets.active
        return team_tickets if member_role && member_role.global_read_ticket?
        return ::Ticket.none unless member_role && member_role.read_ticket?
        team_tickets.where(repo_id: resolve_repo_ids)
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
