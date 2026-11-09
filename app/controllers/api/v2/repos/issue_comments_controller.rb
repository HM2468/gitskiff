# frozen_string_literal: true

# Repo issue comments, oldest first. Anyone who can read the issue may
# comment (same rule as RepoPolicy#create_comment!); only the author edits a
# comment, deletion follows CommentPolicy#destroy! (author or issue deleter).
class Api::V2::Repos::IssueCommentsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::Repos::IssueScoped

  requires_scope 'ticket:read'
  requires_scope 'ticket:write', only: %i[create update destroy]

  before_action :load_issue_team
  before_action :load_issue
  before_action :load_comment, only: %i[update destroy]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/comments
  def index
    comments = Comments::LoadService.new(@repo, current_user, { target_type: 'ticket', target_id: @issue.id }).call
    render_collection(comments, as: :comment)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/comments
  def create
    return validation_failed('body is required', { body: [ 'is missing' ] }) if params[:body].blank?

    reply_id = params[:reply_to_id].to_i
    if reply_id.positive? && !@issue.comments.exists?(id: reply_id)
      return validation_failed('reply_to_id is invalid', { reply_to_id: [ 'is invalid' ] })
    end

    comment = Comments::CreateService.new(@repo, current_user, {
      comment: { target_type: 'Ticket', target_id: @issue.id, body: params[:body].to_s, reply_id: }
    }).call
    return validation_failed(comment.errors.full_messages.to_sentence) unless comment.persisted?

    render_created(comment, as: :comment,
                            location: api_v2_repo_issue_comment_url(params[:namespace_path], params[:repo_path],
                                                                    @issue.ident, comment.id))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/comments/:id
  def update
    return forbidden unless can?(current_user, :modify_comment_main, @comment)
    return validation_failed('body is required', { body: [ 'is missing' ] }) if params[:body].blank?
    return validation_failed(@comment.errors.full_messages.to_sentence) unless @comment.update(body: params[:body].to_s, updated_by: current_user)

    render_resource(@comment, as: :comment)
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/issues/:ident/comments/:id
  # Replies to the comment are deleted with it
  def destroy
    return forbidden unless can?(current_user, :destroy, @comment)

    @comment.destroy!
    head :no_content
  end

  private

  def load_comment
    @comment = @issue.comments.includes(:author).find_by(id: params[:id])
    not_found unless @comment
  end
end
