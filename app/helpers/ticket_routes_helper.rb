# frozen_string_literal: true

# Ticket list / form / show views are shared between team tickets and
# personal-repository issues. `ticket_route` maps a logical route name to the
# matching URL helper for the current context: a personal repository's issues
# live under the repository; everything else is a team ticket. A team
# repository's Tickets tab keeps its list (and filters) on the repository
# page, while new / show / every action go to the team (a new ticket comes
# bound to the repository).
module TicketRoutesHelper
  TICKET_ROUTES = {
    list:                 %i[team_home_tickets repo_issues],
    new:                  %i[new_team_tickets new_repo_issue],
    create:               %i[team_tickets repo_issues_create],
    show:                 %i[team_ticket_show repo_issue],
    update:               %i[team_ticket_update repo_issue_update],
    update_assignee:      %i[team_ticket_update_assignee repo_issue_update_assignee],
    update_collaborators: %i[team_ticket_update_collaborators repo_issue_update_collaborators],
    # Sub-tickets, the repository binding and the recycle bin are team-only: a
    # personal-repository issue is flat, owned by its repo, deleted permanently.
    children:             [ :team_ticket_children, nil ],
    update_repo:          [ :team_ticket_update_repo, nil ],
    recycle_bin:          [ :team_ticket_recycle_bin, nil ],
    recover:              [ :recover_team_ticket, nil ],
    destroy:              %i[team_ticket repo_issue_destroy]
  }.freeze

  def ticket_route(name, ticket = nil, **query)
    team_route, repo_route = TICKET_ROUTES.fetch(name)
    route, args = if repo_ticket_context?
                    [ repo_route, [ params[:namespace], params[:repo_path] ] ]
                  elsif team_repo_ticket_context? && name == :list
                    [ :repo_tickets, [ params[:namespace], params[:repo_path] ] ]
                  else
                    [ team_route, [ ticket_team_param ] ]
                  end
    query = query.merge(repo_id: @repo.id) if name == :new && team_repo_ticket_context?
    args << (ticket.is_a?(Ticket) ? ticket.id : ticket) if ticket
    public_send("#{route}_path", *args, query)
  end

  # A personal repository's issues: the repository owns them
  def repo_ticket_context?
    @repo.present? && !@repo.team_scoped?
  end

  # A team repository's Tickets tab: team tickets bound to the repository
  def team_repo_ticket_context?
    @repo.present? && @repo.team_scoped?
  end

  def ticket_team_param
    return params[:namespace] unless team_repo_ticket_context?

    @repo.team.complete_path.presence || @repo.team.path
  end

  # Rows on a sprint detail page: the destructive row-action slot becomes
  # "remove from sprint" instead of a delete (see teams/ticket_row_actions).
  def sprint_ticket_context?
    @sprint.present?
  end

  # Page of a ticket outside any list context (cross-team lists): the team
  # ticket page for a team ticket, bound to a repository or not; the
  # repository's issue page for a personal-repository issue
  def ticket_page_path(ticket)
    if ticket.team_scoped?
      team_ticket_show_path(ticket.team.complete_path.presence || ticket.team.path, ticket.id)
    else
      repo_issue_path(ticket.repo.namespace.path, ticket.repo.path, ticket.id)
    end
  end
end
