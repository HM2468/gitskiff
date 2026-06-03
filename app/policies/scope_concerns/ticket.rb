module ScopeConcerns
  module Ticket
    extend ActiveSupport::Concern
    included do
      def resolve_tickets
        team_tickets = @team.tickets
        return team_tickets if member_role && member_role.global_read_ticket?
        return ::Ticket.none unless member_role && member_role.read_ticket?
        team_tickets.where(repo_id: resolve_repo_ids)
      end

      def resolve_my_tickets
        ticket_ids = @team.tickets.my_ticket_ids(user)
        if member_role && (member_role.read_ticket? || member_role.global_read_ticket?)
          @team.tickets.where(id: ticket_ids)
        else
          public_repo_ids = @team.repos.public_only.pluck(:id)
          @team.tickets.where(id: ticket_ids, repo_id: public_repo_ids)
        end
      end

      def resolve_repo_tickets(repo)
        tickets = repo.tickets
        return tickets if repo.visibility_public? || (member_role && member_role.global_read_ticket?)
        return ::Ticket.none unless member_role && member_role.read_ticket?
        tickets
      end

      def resolve_link_tickets(ticket, direction = '')
        tickets = if direction.present?
          if direction == 'pre'
            ticket.pre_tickets
          elsif direction == 'latter'
            ticket.latter_tickets.where('"ticket_dependencies".ref_type != :q', q: 'normal')
          elsif direction == 'none'
            ticket.latter_tickets.where('"ticket_dependencies".ref_type = :q', q: 'normal')
          end
                  else
          ticket.link_tickets
                  end
        return tickets if member_role && member_role.global_read_ticket?
        return ::Ticket.none unless member_role && member_role.read_ticket?
        tickets
      end
    end
  end
end
