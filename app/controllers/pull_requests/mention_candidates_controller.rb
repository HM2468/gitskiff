# frozen_string_literal: true

module PullRequests
  # GET /:namespace/:repo_path/pull/:iid/mention_candidates?q= — users for
  # the comment @mention autocomplete. 404 for anyone who may not comment.
  class MentionCandidatesController < RepoResourceController
    def index
      pull_request = @repo.pull_requests.find_by(iid: params[:iid])
      return render_404 unless pull_request && can?(current_user, :create_comment, pull_request)

      result = Mentions::CandidatesService.new(pull_request, current_user, q: params[:q]).call
      render json: Mentions::CandidatesService.json(result.payload[:users], avatar_color: helpers.method(:ui_avatar_color))
    end
  end
end
