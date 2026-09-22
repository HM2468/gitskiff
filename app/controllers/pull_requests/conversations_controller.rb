# frozen_string_literal: true

module PullRequests
  class ConversationsController < RepoResourceController
    def index
      pull_request = @repo.pull_requests.find_by!(iid: params[:iid])
      list = Repos::PullRequests::ConversationService.new(pull_request, params, current_user, view_context).list
      render json: list
    end
  end
end
