# frozen_string_literal: true

module PullRequests
  # GET /:namespace/:repo_path/pull/ticket_candidates?q=&page= — tickets the
  # viewer may link from a pull request of this repository (the new-PR form
  # and the PR sidebar "Linked tickets" dropdown).
  class TicketCandidatesController < RepoResourceController
    def index
      result = Repos::PullRequests::TicketCandidatesService.new(@repo, current_user, params).call
      render json: Repos::PullRequests::TicketCandidatesService.json(
        result.payload[:tickets], page_path: helpers.method(:ticket_page_path)
      )
    end
  end
end
