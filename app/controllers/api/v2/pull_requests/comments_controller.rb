# frozen_string_literal: true

# Pull request comments (conversation and inline), oldest first. Anyone who
# can read the pull request may comment (PullRequestPolicy#create_comment!);
# only the comment author edits or deletes it (CommentPolicy). Other users'
# draft review comments are hidden (404).
class Api::V2::PullRequests::CommentsController < Api::V2::BaseController
  include Api::V2::RepoScoped
  include Api::V2::PullRequests::Scoped

  requires_scope 'pull_request:read'
  requires_scope 'pull_request:write', only: %i[create update destroy]

  before_action :load_pull_request
  before_action :load_comment, only: %i[update destroy]

  # GET /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/comments
  def index
    render_collection(visible_comments, as: :comment)
  end

  # POST /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/comments
  # A `path` makes it an inline comment on one line of the current diff
  def create
    return forbidden unless can?(current_user, :create_comment, @pull_request)
    return validation_failed('body is required', { body: [ 'is missing' ] }) if params[:body].blank?

    reply_id = params[:reply_to_id].to_i
    if reply_id.positive?
      return validation_failed('reply_to_id is invalid', { reply_to_id: [ 'is invalid' ] }) unless visible_comments.exists?(id: reply_id)
      return validation_failed('path cannot be combined with reply_to_id', { path: [ 'is invalid' ] }) if params[:path].present?
    end

    attrs = { target_type: 'PullRequest', target_id: @pull_request.id, body: params[:body].to_s, reply_id:, repo_id: @repo.id }
    if params[:path].present?
      return unless (position = diff_position_attrs)

      attrs[:diff_position_attributes] = position
    end

    comment = Comments::CreateService.new(@repo, current_user, { comment: attrs }).call
    return validation_failed(comment.errors.full_messages.to_sentence) unless comment.persisted?

    render_created(comment, as: :comment,
                            location: api_v2_repo_pull_comment_url(params[:namespace_path], params[:repo_path],
                                                                   @pull_request.iid, comment.id))
  end

  # PATCH /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/comments/:id
  def update
    return forbidden unless can?(current_user, :modify_comment_main, @comment)
    return validation_failed('body is required', { body: [ 'is missing' ] }) if params[:body].blank?
    return validation_failed(@comment.errors.full_messages.to_sentence) unless @comment.update(body: params[:body].to_s, updated_by: current_user)

    render_resource(@comment, as: :comment)
  end

  # DELETE /api/v2/namespaces/:namespace_path/repos/:repo_path/pulls/:iid/comments/:id
  # Replies to the comment are deleted with it
  def destroy
    return forbidden unless can?(current_user, :destroy, @comment)

    @comment.destroy!
    head :no_content
  end

  private

  def visible_comments
    ::Repos::PullRequests::CommentListService.new(@pull_request, current_user).call
  end

  def load_comment
    @comment = visible_comments.find_by(id: params[:id])
    not_found unless @comment
  end

  # Anchors an inline comment to one line of the pull request's current diff:
  # `new_line` alone targets an added or unchanged line, `old_line` alone a
  # removed or unchanged line; the other side is filled in from the diff.
  # Renders 422 and returns nil when the line is not part of the diff.
  def diff_position_attrs
    lines = params.permit(:new_line, :old_line).to_h.symbolize_keys
    if lines.empty? || lines.values.any? { |v| !v.to_s.match?(Gitskiff::Regex::ONLY_DIGITS) }
      validation_failed('new_line or old_line is required with path', { new_line: [ 'is invalid' ] })
      return
    end

    path = params[:path].to_s
    file = @pull_request.valid_diffs? &&
           @pull_request.diffs(expanded: true).diff_files.find { |f| f.new_path == path || f.old_path == path }
    line = file && file.diff_lines.find do |l|
      lines.all? { |side, number| l.public_send(side) == number.to_i }
    end
    unless line
      validation_failed('path / line is not part of the pull request diff', { path: [ 'is invalid' ] })
      return
    end

    { old_path: file.old_path, new_path: file.new_path, old_line: line.old_line, new_line: line.new_line }
  end
end
