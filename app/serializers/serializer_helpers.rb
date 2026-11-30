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

  # Web page of a ticket: a ticket bound to a repository (repository issues
  # and bound team tickets alike) lives under the repository's issues, an
  # unbound team ticket under the team's tickets.
  def ticket_html_url(ticket)
    if ticket.in_repo? && ticket.repo
      repo_html_url(ticket.repo, "/issues/#{ticket.id}")
    else
      html_url("/#{ticket.team&.path}/tickets/#{ticket.id}")
    end
  end
end
