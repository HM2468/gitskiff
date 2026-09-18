# frozen_string_literal: true

module PullRequests
  class CommentsController < RepoResourceController
    include DashboardCommentHelper, CommentsHelper, DiffJsonHelper

    before_action :authenticate_user!
    before_action :set_comment, only: %i[update destroy]

    def create
      comment = Comments::CreateService.new(@repo, current_user, comment_params).call
      render json: comment_create_response(comment)
    end

    def update
      return render_403 unless can?(current_user, :modify_comment_main, @comment)

      @comment.update(body: params.dig(:comment, :body))
      render json: comment_create_response(@comment)
    end

    def destroy
      return render_403 unless can?(current_user, :destroy, @comment)

      @comment.destroy
      head :ok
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
