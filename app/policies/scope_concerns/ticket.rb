module ScopeConcerns
  module Ticket
    extend ActiveSupport::Concern
    included do
      # The team's tickets the member may read — the same rule as a single
      # ticket (TicketPolicy#read!): one bound to a repository is read with
      # the repository access level (resolve_repo_ids: Repo Viewer and above
      # reads every team repository, a public one or an explicit repo_members
      # grant the rest), one without a repository with the team role's ticket
      # read bit — so a member without that bit still gets the tickets bound
      # to the repositories their level opens, and only those. state: an
      # active / deleted scope of Ticket.
      def resolve_tickets(state = :active)
        tickets = @team.tickets.public_send(state)
        in_repos = tickets.where(repo_id: resolve_repo_ids)
        return in_repos unless ticket_reader?

        in_repos.or(tickets.where(repo_id: 0))
      end

      # Of those, the ones the user is in: author, assignee or collaborator
      def resolve_my_tickets
        resolve_tickets.where(id: @team.tickets.my_ticket_ids(user))
      end

      # The tickets bound to one repository of the team (the repository's
      # Tickets tab, the tickets a pull request may link): whoever reads the
      # repository reads them all
      def resolve_repo_issues(repo)
        user.can_read_repo?(repo) ? repo.issues.active : ::Ticket.none
      end

      # The tickets linked to one ticket, the readable ones
      def resolve_link_tickets(ticket, _direction = nil)
        ticket.link_tickets.active.where(id: resolve_tickets.select(:id))
      end

      private def ticket_reader?
        member_role && (member_role.read_ticket? || member_role.global_read_ticket?)
      end
    end
  end
end
