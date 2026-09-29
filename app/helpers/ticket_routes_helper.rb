# frozen_string_literal: true

# Ticket list / form / show views are shared between team tickets and repo
# issues. `ticket_route` maps a logical route name to the matching URL helper
# for the current context: repo issues when @repo is set, team tickets otherwise.
module TicketRoutesHelper
  TICKET_ROUTES = {
    list:                 %i[team_home_tickets repo_issues],
    new:                  %i[new_team_tickets new_repo_issue],
    create:               %i[team_tickets repo_issues_create],
    show:                 %i[team_ticket_show repo_issue],
    update:               %i[team_ticket_update repo_issue_update],
    update_assignee:      %i[team_ticket_update_assignee repo_issue_update_assignee],
    update_collaborators: %i[team_ticket_update_collaborators repo_issue_update_collaborators],
    # Sub-tickets and the recycle bin are team-only: repo issues are flat and
    # deleted permanently.
    children:             [ :team_ticket_children, nil ],
    recycle_bin:          [ :team_ticket_recycle_bin, nil ],
    recover:              [ :recover_team_ticket, nil ],
    destroy:              %i[team_ticket repo_issue_destroy]
  }.freeze

  def ticket_route(name, ticket = nil, **query)
    team_route, repo_route = TICKET_ROUTES.fetch(name)
    args = repo_ticket_context? ? [ params[:namespace], params[:repo_path] ] : [ params[:namespace] ]
    args << (ticket.is_a?(Ticket) ? ticket.id : ticket) if ticket
    public_send("#{repo_ticket_context? ? repo_route : team_route}_path", *args, query)
  end

  def repo_ticket_context?
    @repo.present?
  end
end
