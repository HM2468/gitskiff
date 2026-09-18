# encoding: utf-8

module CommentsHelper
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
end
