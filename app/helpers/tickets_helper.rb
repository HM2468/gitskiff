module TicketsHelper
  include PullRequestsHelper

  # Pull requests linked to a ticket (ticket_links, PR side) that the user
  # may read, newest first, and how many linked ones stay hidden from them.
  # Used by the ticket page (team tickets and personal-repository issues alike).
  def linked_pull_requests_for(ticket, user)
    pull_requests = ticket.linked_pull_requests.order(id: :desc).includes(repo: :namespace)
    readable = pull_requests.select { |pull_request| can?(user, :read, pull_request) }
    [ readable, pull_requests.size - readable.size ]
  end

  def tickets_filter
    {
      all: 'all',
      open: 'open',
      closed: 'closed',
      started: 'started',
      approved: 'approved',
      merged: 'merged'
    }
  end

  # The team ticket page for a team ticket (bound to a repository or not),
  # the repository's issue page for a personal-repository issue — same rule
  # as TicketRoutesHelper#ticket_page_path
  def ticket_path(ticket)
    routes = Gitskiff::Routes.url_helpers
    if ticket.team_scoped?
      routes.team_ticket_show_path(ticket.team.complete_path.presence || ticket.team.path, ticket.id)
    else
      routes.repo_issue_path(ticket.repo.namespace.path, ticket.repo.path, ticket.id)
    end
  end

  # Also called as TicketsHelper.ticket_path by Markdown::References
  module_function :ticket_path
end
