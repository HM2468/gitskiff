module PullRequestsHelper
  include OperateLogs::PullRequestHelper
  include ApplicationHelper

  DIFF_COMMENT_CONTEXT_LIMIT = 4

  # mention_candidates endpoint for the comment editors of the PR (nil turns
  # the @mention autocomplete off)
  def pull_request_mention_url(pull_request = @pull_request)
    return unless pull_request && params[:namespace] && params[:repo_path]

    repo_pull_request_mention_candidates_path(params[:namespace], params[:repo_path], pull_request.iid)
  end

  def url_for_filters(base_path, filters, **overrides)
    merged = (filters || {}).stringify_keys.merge(overrides.stringify_keys.reject { |_, v| v.nil? })
    merged.blank? ? base_path : "#{base_path}?#{merged.to_query}"
  end

  # GitHub trims a multi-line comment's quoted code to its last 4 lines,
  # with a "+N lines" placeholder standing in for the rest. Single-line
  # comments (the common case) are unaffected.
  def diff_comment_context_lines(context_lines)
    lines = Array(context_lines)
    return [ 0, lines ] if lines.size <= DIFF_COMMENT_CONTEXT_LIMIT

    [ lines.size - DIFF_COMMENT_CONTEXT_LIMIT, lines.last(DIFF_COMMENT_CONTEXT_LIMIT) ]
  end

  def pull_request_base_data(pull_request)
    return {} if pull_request.blank?
    {
      id: pull_request.id,
      iid: pull_request.iid,
      title: html_escape(pull_request.display_title),
      path: repo_pull_request_path(pull_request.repo.namespace.path, pull_request.repo.path, iid: pull_request.iid)
    }
  end

  def pr_related_ticket_data(pull_request, ticket_id)
    return {} if pull_request.blank?
    pull_request_base_data(pull_request).merge({
      is_related: ticket_id.zero? ? false : pull_request.related_ticket_links.any? { |link| link.target_id == ticket_id }
    })
  end

  TARGET_READONLY_ITEMS_DISPLAY_LIMIT = 100

  def check_target_readonly_items
    return [] unless @repo.readonly_enabled?

    exist_readonly_items = @repo.readonly_items_under_branch(@pull_request.target_branch)
    return [] if exist_readonly_items.blank?

    origin_modified_items = get_origin_modified_items
    return [] if origin_modified_items.blank?

    readonly_item = []
    origin_modified_items.each do |path|
      return readonly_item if readonly_item.size == TARGET_READONLY_ITEMS_DISPLAY_LIMIT
      readonly_item << path if ReadonlyItem.path_readonly?(exist_readonly_items, path)
    end
    readonly_item
  end

  def get_origin_modified_items
    modified_items = []
    @pull_request.diffs(diff_options).diff_files.each do |item|
      modified_items << item.old_path if item.old_path
    end
    modified_items
  end

  def pull_request_query_builder(options = {})
    exits_opts = {
      status:       params[:status],
      sort:         params[:sort],
      search:       params[:search],
      label_ids:    params[:label_ids],
      label_text:   params[:label_text],
      repo_type: params[:repo_type],
      repo_id: params[:repo_id],
      target_repo: params[:target_repo],
      single_label_text: params[:single_label_text],
      single_label_id: params[:single_label_id]
    }

    if options[:skip_user].blank?
      exits_opts[:scope]= params[:scope]
      exits_opts[:reviewer_id] = params[:reviewer_id]
      exits_opts[:author_id] = params[:author_id]
    end

    exits_opts.merge(options)
  end

  def pull_requests_filter_path(options = {})
    options = pull_request_query_builder(options)

    path = request.path
    path << "?#{options.to_param}"
    path
  end

  def pull_request_path(pull_request, user = nil, opts = {})
    Gitskiff::Routes.url_helpers.repo_pull_request_path(
      pull_request.repo.namespace.path, pull_request.repo.path, iid: pull_request.iid
    )
  end

  def link_to_url(*args, &block)
    if respond_to?(:view_context)
      view_context.link_to(*args, &block)
    else
      link_to(*args, &block)
    end
  end

  def pull_requests_quick_filter_title
    return 'All' if current_user.blank?
    if params[:reviewer_id].to_i == current_user.id
      'My reviews'
    elsif params[:author_id].to_i == current_user.id
      'My creations'
    elsif params[:scope] == 'my-pulls'
      'Related to me'
    else
      'All'
    end
  end

  private
  def link_with_copy(text, copy_text, protection_branch_icon, with_copy)
    content = content_tag(:span, text)
    copy_tag = content_tag(:i, nil, class: 'iconfont icon-clone branch-copy', 'data-clipboard-text' => copy_text.strip)

    if with_copy
      if protection_branch_icon
        protection_branch_icon.concat(content)
      end
      content.concat(copy_tag)
    else
      content.concat(protection_branch_icon)
    end
  end
end
