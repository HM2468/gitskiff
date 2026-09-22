# frozen_string_literal: true

module PullRequests
  class ConversationsController < RepoResourceController
    def index
      items, older_count, before_id = conversation_service.list
      render json: { items:, older_count:, before_id: }
    end

    # Renders the next page of earlier notes/operate logs as HTML, for the
    # "load N earlier" affordance in the conversation timeline. Mirrors the
    # X-Events-* header pattern from UserProfilesController#events.
    def earlier
      items, older_count, before_id = conversation_service.earlier(before_id: params[:before_id].to_i)

      response.set_header('X-Conversation-Older-Count', older_count.to_s)
      response.set_header('X-Conversation-Next-Before-Id', before_id.to_s)

      render partial: 'repo_pull_requests/conversation_items', formats: [ :html ],
             locals: { items:, pull_request: }
    end

    private

    def conversation_service
      Repos::PullRequests::ConversationService.new(pull_request, params, current_user, view_context)
    end

    def pull_request
      @pull_request ||= @repo.pull_requests.find_by!(iid: params[:iid])
    end
  end
end
