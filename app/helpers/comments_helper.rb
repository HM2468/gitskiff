# encoding: utf-8

module CommentsHelper
  include PunditCan

  def url_to_pull_request_comment(comment, pull_request = nil, opts = {})
    pull_request ||= comment.try(:target)
    return if pull_request.blank?
    anchor = comment ? comment.anchor : opts[:anchor]

    repo_pull_request_path(pull_request.repo.namespace.path, pull_request.repo.path, iid: pull_request.iid, anchor:)
  end

  def pr_root_comments(comment_scope)
    all_comments = comment_scope.map { |c| as_pr_conversion_comment(c) }
    result = all_comments.select { |c| c[:root_node] }
    result.each { |c| c[:descendants] = all_comments.select { |n| n[:root_id] == c[:id] } }
    result
  end

  def update_comment_path(comment)
    return unless comment.try(:valid?)
    repo_comment_path(comment.repo.namespace.path, comment.repo.path, id: comment.id) if comment.repo
  end

  def reviewed_comment_view_content(comment, controller)
    if !comment.is_private?
      view_context.markup_s(comment.body, pipeline: :comment, repo: comment.repo, note: comment)
    else
      view_context.markup_s(comment.body, pipeline: :comment, repo: comment.repo, note: comment, cache_key: CacheKey.note_markdown(comment))
    end
  end

  def basic_comment_template(comment)
    comment_html = reviewed_comment_view_content(comment, params[:controller])

    data = {
      id: comment.id,
      pr_review: comment.for_pr_review?,
      pr_review_state: comment.pr_review&.state,
      ancestor_ids: comment.ancestor_ids,
      type: 'pull_request_comment',
      update_path: update_comment_path(comment),
      data: {
        note: comment.body,
        note_html: comment_html,
        created_at: comment.created_at,
        updated_at: comment.updated_at
      },
      root_node: comment.root?,
      root_id: comment.root? ? nil : comment.root_comment_id,
      author: UserSerializer.represent(comment.author),
      reactions: build_reactions_with_user(comment),
      repo_role: comment.repo.try('human_brief_role', comment.author),
      operating: {
        can_modify: can?(current_user, :modify_comment_main, comment),
        can_delete: can?(current_user, :destroy, comment)
      }
    }
    data[:author][:remark] = @team&.member(comment.author.id)&.remark

    if comment.parent.present?
      data[:parent] = {
        id: comment.parent.id,
        author: UserSerializer.represent(comment.parent.author)
      }
      data[:parent][:author][:remark] = @team&.member(comment.parent.author.id)&.remark
    end

    if comment.diff_position
      dp = comment.diff_position
      data[:diff_position_id] = dp.id
      data[:outdated] = dp.outdated?
      data[:position] = dp.attrs.merge(updated_at: dp.updated_at)
      data[:path] = repo_pull_request_path(
        dp.repo.namespace.path, dp.repo.path,
        iid: dp.pull_request.iid,
        head_sha: dp.head_sha,
        base_sha: dp.base_sha
      )
      data[:data][:line_code] = dp.line_code
    end

    data
  end

  def as_pr_conversion_comment(comment)
    result = basic_comment_template(comment)
    result.merge!(
      {
        item_kind: 'note',
        created_at: comment.created_at.to_i
      }
    )

    result
  end

  def build_reactions_with_user(comment)
    ori_reactions = []

    comment.reactions.each do |reaction|
      comment_reaction = {
        id: reaction.id,
        target_id: reaction.target_id,
        target_type: reaction.target_type,
        user_id: reaction.user_id,
        user: UserSerializer.represent(reaction.user),
        text: reaction.text
      }
      comment_reaction[:user][:remark] = @team&.member(reaction.user.id)&.remark

      ori_reactions << comment_reaction
    end

    ori_reactions
  end

  def comment_create_response(comment)
    result = basic_comment_template(comment)
    result[:position] = comment.diff_position.original_backup if comment.diff_position
    result[:error] = comment.errors.full_messages if comment.errors.present?
    if comment.diff_position_id.present?
      dp_root_comments = if comment.for_pr_review?
                           comment.diff_position.comments.map { |c| as_pr_conversion_comment(c) }
                         else
                           pr_root_comments(comment.diff_position.comments)
                         end
      result[:diff_position] = as_to_solve_data(comment.diff_position, dp_root_comments)
    end
    result
  end
end
