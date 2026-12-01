# frozen_string_literal: true

# Instance helpers shared by Alba resources (`include SerializerHelpers`).
# Absolute URLs need `params[:base_url]`, which Api::V2::BaseController passes;
# without it (Web callers) the site-relative path is returned.
module SerializerHelpers
  def html_url(path)
    "#{params[:base_url]}#{path}"
  end

  def repo_html_url(repo, suffix = nil)
    html_url("/#{repo.path_with_namespace}#{suffix}")
  end

  # Web page of a ticket: a team ticket — bound to a repository or not —
  # lives under the team's tickets, a personal-repository issue under the
  # repository's issues.
  def ticket_html_url(ticket)
    if ticket.team_scoped?
      html_url("/#{ticket.team.path}/tickets/#{ticket.id}")
    else
      repo_html_url(ticket.repo, "/issues/#{ticket.id}")
    end
  end
end
