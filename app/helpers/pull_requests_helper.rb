module PullRequestsHelper
  include OperateLogs::PullRequestHelper
  include ApplicationHelper

  def pr_ticket_reactions(target, team)
    res = [ { target_id: target.id, text: '+1', count: 0, users: [] }, { target_id: target.id, text: '-1', count: 0, users: [] } ]
    reactions = target.reactions.format_h(current_user, team)
    res[0] = res[0].merge(reactions.delete(reactions.find { |s| s[:text] == '+1' })) rescue res[0]
    res[1] = res[1].merge(reactions.delete(reactions.find { |s| s[:text] == '-1' })) rescue res[1]
    res + reactions
  end

  def pull_request_base_data(pull_request)
    return {} if pull_request.blank?
    {
      id: pull_request.id,
      iid: pull_request.iid,
      title: html_escape(pull_request.display_title),
      path: repo_pull_request_path(pull_request.repo, pull_request)
    }
  end

  def get_pr_assigners(target, repo_users)
    ids = repo_users.map(&:id)
    users = repo_users + target.select { |a| ids.exclude?(a.user_id) }.map(&:user)
    users = (users - [ current_user ]).unshift(current_user) if users.include?(current_user)
    users
  end

  def pr_related_ticket_data(pull_request, ticket_id)
    return {} if pull_request.blank?
    pull_request_base_data(pull_request).merge({
      is_related: ticket_id.zero? ? false : pull_request.related_ticket_tasks.any? { |task| task.targetable_id == ticket_id }
    })
  end

  def new_pull_request_data(pull_request)
    source = pull_request.source
    target = pull_request.repo
    return unless source && target
    {
      path_with_namespace: target.path_with_namespace,
      repo_pull_path: repo_pull_path(target),
      source_namespace: source.namespace.path,
      source_branch: pull_request.source_branch,
      source_branches_path: pull_request_branches_repo_path(source),
      target_namespace: target.namespace.path,
      target_branch: pull_request.target_branch,
      target_branches_path: pull_request_branches_repo_path(target),
      target_repos_path: pull_request_targets_repo_path(source),
      source_repo: pull_request.source.id
    }
  end

  def pull_request_tab(pull_request, tab, view)
    tab ||= if view == 'parallel' || view == 'one'
              'files'
            else
              'comments'
            end
  end

  def pr_css_classes(pr)
    classes = 'pull-request'
    classes << ' closed' if pr.closed?
    classes << ' merged' if pr.merged?
    classes
  end

  def build_repo_items(pull_request, repos, field)
    @items = repos.collect do |repo|
      @data_link = repo_ubpull_path(
          repo,
          (field == 'source') ? repo.namespace.path : pull_request.source.namespace.path,
          pull_request.source_branch,
          (field == 'target') ? repo.namespace.path : pull_request.repo.namespace.path,
          pull_request.target_branch
      )
      [ repo.to_param, repo.id, @data_link ]
    end
  end

  TARGET_READONLY_ITEMS_DISPLAY_LIMIT = 100

  def check_target_readonly_items
    return [] unless @repo.paid_team_and_readonly_enabled?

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
      milestone_id: params[:milestone_id],
      sort:         params[:sort],
      search:       params[:search],
      label_ids:    params[:label_ids],
      label_text:   params[:label_text],
      priority:     params[:priority],
      repo_type: params[:repo_type],
      repo_id: params[:repo_id],
      target_repo: params[:target_repo],
      single_label_text: params[:single_label_text],
      single_label_id: params[:single_label_id]
    }

    if options[:skip_user].blank?
      exits_opts[:scope]= params[:scope]
      exits_opts[:assignee_id] = params[:assignee_id]
      exits_opts[:author_id] = params[:author_id]
      exits_opts[:tester_id] = params[:tester_id]
    end

    exits_opts.merge(options)
  end

  def pull_requests_filter_path(options = {})
    options = pull_request_query_builder(options)

    path = request.path
    path << "?#{options.to_param}"
    path
  end

  def pull_requests_path_url(repo, ref, options = {})
    options[:source_repo] = repo.id

    begin
      target = repo.parent.present? && can?(current_user, :write_pull_request, repo.parent) ? repo.parent : repo
      target_dufualt_branch = target.default_branch
      @pull_requests_path_url = repo_ubpull_path(target, repo.namespace.path, ref, target.namespace.path, target_dufualt_branch, options)
    rescue
      @pull_requests_path_url = new_repo_pull_request_path(repo, options)
    end
  end

  def sync_pull_requests_path_url(repo, ref, options = {})
    options[:source_repo] = repo.id

    begin
      target = repo.parent.present? && can?(current_user, :write_pull_request, repo.parent) ? repo.parent : repo
      target_dufualt_branch = target.default_branch
      @pull_requests_path_url = repo_ubpull_path(target, target.namespace.path, target_dufualt_branch, repo.namespace.path, ref, options)
    rescue
      @pull_requests_path_url = new_repo_pull_request_path(repo, options)
    end
  end

  def pr_states_text
    {
        open:   'Open',
        merged: 'Merged',
        closed: 'Closed'
    }
  end

  def pr_sorts_text
    {
      'default': 'Sorting',
      'created_at desc': 'created',
      'closed_at desc':  'merged',
      'priority desc': 'High priority',
      'priority asc': 'Low priority'
    }
  end

  def pull_request_path(pull_request, user = nil, opts = {})
    url_helpers = Gitskiff::Routes.url_helpers
    show_files = opts[:show_files] || false
    user ||= current_user

    if can_link_team?(user, pull_request)
      if show_files
        ProUrl.pull_request(pull_request, tab: 'files')
      else
        ProUrl.pull_request(pull_request)
      end
    else
      if show_files
        url_helpers.files_repo_pull_request_path(pull_request.repo, pull_request)
      else
        url_helpers.repo_pull_request_path(pull_request.repo, pull_request)
      end
    end
  end

  def link_to_url(*args, &block)
    if respond_to?(:view_context)
      view_context.link_to(*args, &block)
    else
      link_to(*args, &block)
    end
  end

  def group_pr_or_ticket_state_count(id, object, state, query)
    object = object.where(state:)
    if query.present?
      object = object.search(query)
    else
      query = 'none'
    end
    key_name = "#{Ticket::COUNT_GROUP_TICKETS}#{id}"
    field = "#{object.klass.name.downcase}_state_#{state}_search_#{query}"
    count = Rails.cache.hget(key_name, field)

    if count.blank?
      count = object.count
      Rails.cache.hset(key_name, field, count)
      Rails.cache.expireat(key_name, 1.day.to_i)
    end
    count.to_i
  end

  def pull_requests_quick_filter_title
    return 'All' if current_user.blank?
    if params[:tester_id].to_i == current_user.id
      'My tests'
    elsif params[:assignee_id].to_i == current_user.id
      'My reviews'
    elsif params[:author_id].to_i == current_user.id
      'My creations'
    elsif params[:scope] == 'my-pulls'
      'Related to me'
    else
      'All'
    end
  end

  def pr_state_to_text(state)
    case state
    when 'all'
        'All'
    when nil, 'opened'
        'Open'
    when 'merged'
        'Merged'
    else
        'Closed'
    end
  end

  def pr_state_count_by(state)
    case state
    when 'all'
      @total_count
    when 'opened'
      @open_count
    when 'merged'
      @merged_count
    when 'closed'
      @close_count
    end
  end

  def pull_request_link(pull_request, **options)
    repo = pull_request.repo
    source_branch = pull_request.source_branch
    protection_branch_icon = ''
    if protection_branch = repo.protected_branches.really_protected.find_by_name(source_branch)
      protection_rule = protection_branch.current_protection_rule
      protection_branch_icon = content_tag(:i, nil, class: 'iconfont icon-shieldlock protected-branch-popup', 'data-title' => 'Protected Branch', 'data-content' => ('Protection rule: %{wildcard}' % { wildcard: protection_rule.wildcard }))
    end

    text = "#{pull_request.source.namespace.human_name rescue t('removed_user') }:#{pull_request.source_branch}"
    link = repo_tree_path(pull_request.source, pull_request.source_branch) rescue '#'
    content = link_with_copy(text, pull_request.source_branch, protection_branch_icon, options[:with_copy])
    link_to(content, link, options)
  end

  def pull_request_target_link(pull_request, **options)
    repo = pull_request.repo
    target_branch = pull_request.target_branch
    text = "#{pull_request.repo.namespace.human_name}:#{pull_request.target_branch}"
    if protection_branch = repo.protected_branches.really_protected.find_by_name(target_branch)
      protection_rule = protection_branch.current_protection_rule
      protection_branch_icon = content_tag(:i, nil, class: 'iconfont icon-shieldlock protected-branch-popup', 'data-title' => 'Protected Branch', 'data-content' =>('Protection rule: %{wildcard}' % { wildcard: protection_rule.wildcard }))
    end

    content = link_with_copy(text, pull_request.target_branch, protection_branch_icon, options[:with_copy])
    link_to content, repo_tree_path(repo, target_branch), options
  end

  def pr_merger_states(pr)
    arr = []
    arr <<  t('pull_request.unchecked') if pr.need_check?
    arr <<  t('pull_request.not_tested') if pr.need_test?
    arr <<  t('pull_request.api_unreviewed') if pr.need_api_review?
    arr
  end

  def merge_conditions_text(pull_request)
    arr = []
    arr << t('pull_request.pull_request_need_review', num: pull_request.pr_assign_num) if pull_request.pr_assign_num > 0
    arr << t('pull_request.pull_request_need_test', num: pull_request.pr_test_num) if pull_request.pr_test_num > 0
    arr << t('pull_request.pull_request_need_api_review', num: pull_request.pr_api_review_num) if pull_request.pr_api_review_num > 0

    "#{t('pull_request.pull_request_can_merge_after_approve')}#{arr.join(t('pull_request.pull_request_can_merger_with'))}#{t('pull_request.pull_request_can_merge_after_review')}"
  end

  def new_can_be_merged_tip
    return if @pull_request.source_repo.blank? || @pull_request.errors.any? || @target_readonly_items.present?

    merge_state = @pull_request.compare.can_be_merged? ? 'succ' : 'error'
    content_tag :div, class: "merge-state #{merge_state}" do
      content_tag(:i, nil, class: "iconfont icon-merge-#{merge_state}") + "\n#{t("pull_request.merge_text_of_#{merge_state}")}"
    end
  end

  def new_pull_request_error_message
    if @pull_request.errors.any?
      content_tag :div, class: 'ui message red' do
        @pull_request.errors.full_messages.map { |message| content_tag :p, message }.join().html_safe
      end
    elsif @target_readonly_items.present?
      content_tag :div, class: 'ui message red' do
        content_tag :b, t('readonly.pr_not_allowed_create') + \
        @target_readonly_items.map { |readonly_file| content_tag :p, readonly_file }.join().html_safe
      end
    end
  end

  def url_for_filters(base_path, current_filters, overrides = {})
    merged = current_filters.merge(overrides.stringify_keys).compact_blank
    merged.delete('page')
    merged.empty? ? base_path : "#{base_path}?#{merged.to_param}"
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
