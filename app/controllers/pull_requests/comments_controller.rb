# frozen_string_literal: true

module PullRequests
  class CommentsController < RepoResourceController
    include CommentsHelper, DiffJsonHelper

    before_action :authenticate_user!
    before_action :set_comment, only: %i[update destroy]

    def create
      permitted = comment_params
      # CreateService deletes :reply_id off this same hash in place, so grab
      # it before calling — otherwise it always reads back nil afterwards.
      was_a_reply = permitted[:comment][:reply_id].present?
      comment = Comments::CreateService.new(@repo, current_user, permitted).call
      response = comment_create_response(comment)

      if params[:render_html].present? && comment.persisted?
        # The rendered reply / edit forms point their @mention autocomplete at the PR
        @pull_request = comment.target
        if response[:diff_position] && !was_a_reply
          # A brand-new diff_position comment (no existing thread on this
          # line yet) — the caller has nowhere to insert a lone note, so hand
          # back the whole thread wrapper (header, code context, reply box,
          # resolve button) ready to drop in next to the diff row.
          response[:thread_html] = render_to_string(
            partial: 'repo_pull_requests/diff_thread',
            formats: [:html],
            locals: { item: response[:diff_position] }
          )
        else
          response[:note_html] = render_to_string(
            partial: 'repo_pull_requests/thread_note',
            formats: [:html],
            locals: { note: response }
          )
        end
      end

      render json: response
    end

    def update
      return render_403 unless can?(current_user, :modify_comment_main, @comment)

      @comment.update(body: params.dig(:comment, :body), updated_by: current_user)
      render json: comment_create_response(@comment)
    end

    def destroy
      return render_403 unless can?(current_user, :destroy, @comment)

      target = @comment.target
      @comment.destroy
      render json: { comment_count: target.reload.comment_count }
    end

    private

    def set_comment
      @comment = Comment.find(params[:id])
    end

    def comment_params
      {
        comment: params.require(:comment)
                       .permit(:body, :target_id, :target_type, :reply_id, :diff_position_id,
                               diff_position_attributes: %i[new_path old_path new_line old_line
                                                            base_sha start_sha head_sha])
                       .to_h
                       .merge(repo_id: @repo.id)
      }
    end
  end
end
