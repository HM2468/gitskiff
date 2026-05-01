# encoding: utf-8

module ReposHelper
  REPO_NAV_ACTIVE   = 'flex items-center gap-1.5 px-3 py-3 text-base font-semibold text-gray-900 border-b-2 border-[#fd8c73] whitespace-nowrap'
  REPO_NAV_INACTIVE = 'flex items-center gap-1.5 px-3 py-3 text-base font-medium text-gray-600 hover:text-gray-900 border-b-2 border-transparent hover:border-gray-300 transition-colors whitespace-nowrap'

  def repo_nav_tab_class(tab)
    active = case tab
             when :code          then controller_name == 'repos'
             when :issues        then controller_name == 'tickets'
             when :pull_requests then controller_name == 'pull_requests'
             when :wiki          then controller_name == 'wikis'
             when :insights      then controller_name == 'insights'
             when :settings      then controller_name == 'repo_settings'
             end
    active ? REPO_NAV_ACTIVE : REPO_NAV_INACTIVE
  end


  def gitskiff_flow_branch_models
    Gitskiff::GitskiffFlow::BRANCH_MODEL
  end

  def template_tag(repo)
    return unless can?(current_user, :read, repo.template)

    content_tag(:div, class: 'template-message') do
      t('repo_template.source_html', identity: link_to(repo.template.name_with_namespace, repo_path(repo.template)))
    end
  end

  def remove_from_repo_team_message(repo, user)
    text = "#{t('team.nav.members.confirm_1')} #{user.display_name} #{t('team.nav.members.from')} #{repo.display_name} #{t('team.nav.members.confirm_2')}"
    if repo.creator == user
      @rv_repo_namespace ||= repo.namespace
      namespace = @rv_repo_namespace.is_a?(Team) ? @rv_repo_namespace : repo
      text = "#{text} #{t('team.nav.members.confirm_3')}#{namespace.class.model_name.human}#{t('note.role_owner')}"
    end
    text
  end

  def repo_users_select_tag(id, opts = {})
    css_class = 'ajax-users-select w560'
    css_class << ' multiselect' if opts[:multiple]
    css_class << " #{opts[:class]}" if opts[:class]
    value = opts[:selected] || ''

    hidden_field_tag(id, value, class: css_class)
  end

  def repo_link_title(repo, attr = nil)
    attribute = attr ? " / #{attr}" : ''
    title = content_tag(:span, truncate(repo.display_name, length: 35)) + attribute

    if repo.namespace
      namespace = content_tag(:span, "#{repo.namespace.human_name} / ", class: 'tiny')
      title = namespace + title
    end

    title
  end

  def link_to_repo(repo)
    return content_tag(:span, t('repo_delete')) if repo.blank?
    link_to repo, target: '_blank' do
      repo_link_title(repo)
    end
  end

  def link_to_repo_ticket(repo)
    return link_to_repo(repo) unless repo.tickets_enabled
    team = repo.team
    if team&.has_member?(current_user)
      ticket_path = ProUrl.ticket_list(team)
    else
      ticket_path =  repo_tickets_path(repo)
    end

    link_to repo_link_title(repo), ticket_path, class: 'to-ticket hover-color', target: '_blank'
  end

  def link_to_repo_pull_request(repo, el_class: '')
    if repo.repo_exist? && repo.pull_requests_enabled
      link_to repo_pull_requests_path(repo), target: '_blank', class: el_class do
        repo_link_title(repo)
      end
    else
      link_to_repo(repo)
    end
  end

  def create_repo_url(path)
    if path.blank? || !Namespace.exists?(path:)
      "/#{current_user.username}/repos"
    else
      "/#{path}/repos"
    end
  end

  def new_repo_language_cache_key
    [ 'new_repo', 'select_language', getlocal ]
  end

  def link_to_member(repo, author, opts = {})
    default_opts = { avatar: true, name: true }
    opts = default_opts.merge(opts)

    return '(Do not exist)' unless author

    author_html = ''

    # Build avatar image tag
    author_html << avatar_tag(author, size: 16, style: 'border-radius: 2rem;', class: opts[:img_class] ? opts[:img_class] : 'ui avatar image mini circular') if opts[:avatar]

    # Build name span tag
    author_html << content_tag(:span, sanitize(author&.nickname(current_user, @team)), class: 'author', data: { username: sanitize(author.username) }) if opts[:name]

    author_html = author_html.html_safe

    link_to(
      author_html, user_path(author),
      class: "author_link avatar #{opts[:link_class]} #{"js-popover-card" if opts[:popover]}",
      target: '_blank',
      data: { username: opts[:popover] ? sanitize(author.username): '' }
    ).html_safe
  end

  def link_to_author_member(repo, author, opts = {})
    default_opts = { avatar: true, name: true }
    opts = default_opts.merge(opts)

    return '(Do not exist)' unless author

    author_html = ''

    # Build avatar image tag
    author_html << avatar_tag(author, size: 16, class: opts[:img_class] ? opts[:img_class] : 'mini avatar circular ui image') if opts[:avatar]
    # Build name span tag
    author_html << sanitize(author.display_name) if opts[:name]

    author_html = author_html.html_safe

    link_to(
      author_html, user_path(author),
      class: "author avatar #{"js-popover-card" if opts[:popover]}",
      name: author.display_name,
      username: author.username,
      style: 'width: inherit; margin-right: 4px; margin-top: -1px',
      data: { username: author.username }
    ).html_safe
  end

  def repo_icon_title(repo)
    if repo.visibility_public? && !repo.fork?
      title = t('repo.is_public_repo')
    elsif repo.visibility_public? && repo.fork?
      title = t('repo.is_fork_public_repo')
    elsif repo.visibility_private? && !repo.fork?
      title = t('repo.is_private_repo')
    elsif repo.visibility_private? && repo.fork?
      title = t('repo.is_fork_private_repo')
    elsif repo.visibility_internal?
      title = t('repo.is_team_internal_repo')
    end
    title
  end

  def repo_title(repo, opts = {})
    if repo.present?
      length = opts.fetch(:length, 30)
      icon = opts[:icon] || false
      icon_append_class = opts[:icon_class] || false
      owner = opts[:owner] || false
      in_team = opts[:team] || false
      lang = opts[:lang] || false
      recommend = opts[:recommend] || false
      refresh = opts[:refresh] || false
      repo_path = opts[:repo_path] || repo_path(repo)
      target = opts[:target] || '_blank'
      block_lable = opts[:block_lable] || false
      single_link = opts[:single_link].present?

      if repo.namespace
        badges = ''
        html = ''.html_safe
        title = repo.namespace.human_name
        if in_team && (team = repo.team).present?
          icon_class = 'icon-team-badge'
          href_title = t('repo.is_team_repo')
          html += ("<a href='#{user_path(team)}'><i class=\"iconfont #{icon_class}\" title=\"#{href_title}\"></i></a> ").html_safe
        end
        icon_class = repo_icon(repo)
        icon_class = "#{icon_class} #{icon_append_class}" if icon_append_class
        html += ("<i class=\"#{icon_class}\" title=\"#{repo_icon_title(repo)}\"></i> ").html_safe if icon
        if single_link
          html += link_to("#{owner ? repo.display_content('name_with_namespace') : repo.display_name}", repo_path, target:)
        else
          repo_name = length ? repo.display_name.truncate(length) : repo.display_name
          html += link_to(simple_sanitize(title), user_path(repo.namespace.path), title: "#{title}", class: 'author') + '/' if owner

          html += link_to(repo_name, repo_path, title: "#{repo_name}", class: 'repository', target:, style: 'padding-bottom: 0px; margin-right: 4px')
        end
        html += "<div class='ui label basic mini red ml-1' style='vertical-align: middle;margin-top: -4px;'>#{repo.status_name}</div>".html_safe unless repo.started?
        lang_html = render('repos/language_stats', repo:) if lang and repo.language
        badges += lang_html.rstrip if lang_html
        unless repo.parent.present?
          if repo.import_url.present? && refresh && current_user && ((admin_repo = can?(current_user, :setting, repo)) || current_user.admin_role?)
            badges += "<a href='javascript:void(0)' id='btn-sync-from-github' title='#{t('repo.fouce_update', url: repo.import_url)}' class='sync-repo-btn #{'disabled' if !admin_repo}'><img src='/assets/ic-synchronize.svg' class='icon-sync'></img></a>".html_safe
          end
        end
        badges += render('repos/recommend', repo:) if recommend
        badges += '<span class="ui basic mini red label" style="margin-left: 6px">Blocked</span>' if block_lable && repo.block?
        if badges.length > 0
          raw ('<span class="repo-title">' + html + '</span><span class="repo-badges">' + badges + '</span>')
        else
          html
        end
      else
        link_to(repo.display_name, repo_path, class: 'repository')
      end
    else
      'Repository has been deleted'
    end
  end

  def user_star_repo?
    @user_star_repo ||= Star.user_star_repo?(current_user, @repo)
  end

  def star_class
    if !g_user?
      return ' star-container'
    end

    if user_star_repo?
      ' star-container stared'
    else
      ' star-container'
    end
  end

  def user_watch_repo?
    @user_watch_repo ||= Watch.user_watch_repo?(current_user, @repo)
  end

  def user_watch_repo_record
    return @user_watch_repo_record if defined? @user_watch_repo_record
    @user_watch_repo_record = Watch.user_watch(current_user, @repo)
  end

  def current_user_had_forked?(repo_id, current_user_id)
    Repo.exists?(parent_id: repo_id, creator_id: current_user_id)
  end

  def watch_class
    if !g_user?
      return ' watch-container'
    end

    if user_watch_repo?
      ' watch-container watched'
    else
      ' watch-container'
    end
  end

  def repo_pull_requests_active_count
    Rails.cache.fetch(CacheKey.pull_requests_active_count(@repo.id), expires_in: 1.week) do
      @repo.pull_requests.active.count(:id) rescue 0
    end
  end

  def repo_attach_files_count
    Rails.cache.fetch("#{@repo.id}_attach_files_count", expires_in: 1.week) do
      @repo.attach_files.without_attacheable.count rescue 0
    end
  end

  def team_member_all_count
    UsersRepo.user_repo_ids_set_with_cache(@repo.id).count
  end

  def team_member_count_hash
    @team_member_count_hash ||= @repo.users_repos.group(:repo_access).count
  end

  def repo_name_array(path)
    namespace = Namespace.find_by_path(path)
    namespace.present? ? namespace.namespace_repos.pluck('path') : current_user.namespace.repos.pluck('path')
  end

  def repo_public?(path)
    false
  end

  def donate_message
    @html = ''
    @sty_status = 0
    @repo.donates.each do |donate|
      if donate.status == 1
        @sty_status += 1
        @html << "<div class='qrcode_cs'><p><div class='#{donate.donate_type}'></div></p><img src=#{donate.donate_pic} width=300 height=300 style='margin-right: 30px;' /></div>"
      end
    end
    if @sty_status == 0
      @html << "<div id='no_donate'></div>"
    else
      @html << "<style>.qrcode_cs{width:#{@sty_status == 2 ? '50%':'100%'}}</style>"
    end
    @html.html_safe
  end

  def repo_select_vars(team_id = nil)
    repos = current_user.authorized_repos
    if team_id.present? && team_id != 0
      repos = repos.where(team_id:)
    end
    repos.map do |p|
      { val: p.path_with_namespace, name: p.name_with_namespace }
    end
  end

  def team_namespace_select_vars(without_me = nil)
    items = []
    items += current_user.teams.select { |ent| can?(current_user, :create_repo, ent) }
    paths = []
    items.each do |item|
      next if item == without_me
      case item.class.name
      when 'Team'
        paths << { id: item.id, name: item.display_name, path: "#{item.path}", label_name: t('new_repo.team_label') }
      end
    end

    team_users = @team.all_users.select('users.id, users.username, users.name, members.remark')
    namespaces = Namespace.where(owner_id: team_users.collect(&:id), type: nil)
    team_users.each do |user|
      namespace = namespaces.find { |n| n.owner_id == user.id }
      next if namespace.blank? || namespace == without_me
      name = user.remark.present? ? user.remark : user.display_name
      paths << { name:, path: "#{namespace.path}", label_name: t('team.index.members') }
    end

    paths
  end

  def committer_link_tag(identity, committer, repo, ref, contributions)
    committer_data = committer_data(identity, committer, repo, ref)

    user_link = lambda do |content = nil, class_name|
      if committer_data[:is_gitskiff_user]
        link_to (content || committer_data[:name]), committer_data[:user_path], class: class_name
      else
        mail_to committer_data[:email], (content || committer_data[:name]), class: class_name
      end
    end

    image_link = image_tag committer_data[:image_path], class: 'ui avatar s16 image js-popover-card'

    composite_score = contributions&.find { |c| c.user_id == identity }&.composite_percent
    content_tag(:div, class: 'item user-list-item') do
      content_tag(:div, class: 'd-flex', data: { username: committer_data[:username] }) do
        user_link.call(image_link, 'flex-shrink-0') +
        content_tag(:div, class: 'content') do
          user_link.call(nil, 'username') +
          link_to("Commits: #{committer_data[:commits_count]}", committer_data[:commit_path], class: 'sub-info') +
          if composite_score.present? && composite_score > 0
            link_to(t('repo.contrib.score', score: (composite_score * 100).to_i), 'javascript:;', class: 'sub-info js-contrib-info__toggle')
          end
        end
      end
    end +
    content_tag(:div, class: 'contributor-info', data: { identity:, name: committer_data[:name] }) do
      content_tag(:div, class: 'ui active inverted dimmer') do
        content_tag(:div, nil, class: 'ui loader')
      end
    end
  end

  def committer_data(identity, committer, repo, ref)
    user = User.find_by(id: identity.to_i) if identity.is_a?(Integer)
    name, email = committer.name, committer.email unless user
    {
      name: user ? user.display_name : name,
      committer_name: user ? user.username : email,
      email:,
      username: user ? user.username : '',
      is_gitskiff_user: !!user,
      user_path: (user_path(user) if user.present?),
      image_path: user.nil? ? User.new(name:).avatar_url(30) : user.avatar_url(30),
      commits_count: committer.count,
      commit_path: "#{repo_path(repo)}/commits/#{ref}?user=#{user ? user.username : email}"
    }
  end

  def is_repo_member_not_admin?(user, repo)
    return unless user && repo

    user.id != repo.creator_id &&
      user_is_team_member?(user, repo) &&
      user.get_access(repo) < UsersRepo::MASTER
  end

  def show_repo_size(size)
    size.to_i == 0 ? '< 1' : size.to_i
  end

  def markdown_img_link(img_src, link_to, alt = '')
    sprintf('[![%s](%s)](%s)', alt, img_src, link_to)
  end

  def html_img_link(img_src, link_to, alt = '')
    sprintf("<a href='%s'><img src='%s' alt='%s'></img></a>", link_to, img_src, alt)
  end

  def get_first_repo_category(category)
    if category.parent_id == RepoTag.repo_category_id
      category
    elsif category.parent.try(:parent_id) == RepoTag.repo_category_id
      category.parent
    end
  end

  def repo_nav_statistics_path(repo)
    if can?(current_user, :is_team_member, repo)
      return detail_repo_path(repo) unless can?(current_user, :download_code, repo)
      stats_repo_repository_path(repo, repo.default_branch)
    elsif can?(current_user, :download_code, repo)
      repo_graph_path(repo, repo.default_branch)
    end
  end

  def valid_repo_docs?(lang)
    (!@repo.fork? || current_user.try('admin_role?')) && (@repo.lang.blank? || @repo.lang.try(:ident).to_s.downcase == lang) && @repo.valid_repo?
  end

  def repo_ignore_text(lang)
    # lang = lang.to_s.gsub('Global/', '')
    t("gitignore.#{lang.downcase}", default: lang)
  end

  def service_guide_state
    return false unless current_user
    Rails.cache.get("@@service_guide_state_#{current_user.id}@@") == 'true' ||
    !current_user.show_service_menu?
  end

  def repo_badge_theme_data(theme = nil)
    base = {
      left_bg_color: '#C71D24',
      right_bg_color: '#303642',
      text_color: '#FFFFFF',
      stroke: 'none',
      right_stroke: 'none',
      logo_color: '#FFFFFF'
    }

    case theme
    when 'gray'
      base.merge!(
        left_bg_color: '#303642',
        right_bg_color: '#FFFFFF',
        text_color: '#303642',
        right_stroke: '#DCE3E8'
      )
    when 'white'
      base.merge!(
        left_bg_color: '#FFFFFF',
        right_bg_color: '#FFFFFF',
        text_color: '#303642',
        stroke: '#DCE3E8',
        logo_color: '#C71D24'
      )
    when 'gvp'
      base.merge!(
        left_bg_color: '#B58F44',
        right_bg_color: '#FFFFFF',
        text_color: '#B69046',
        stroke: '#B69046',
      )
    end

    base
  end

  def pr_assign_data(repo)
    base_data = {
      id: repo.id,
      users: users_data(repo.users)
    }

    default_review_rule = repo.default_review_rule
    if default_review_rule.present?
      data = base_data.merge({
        pr_assign_num: default_review_rule.review_condition,
        pr_test_num: default_review_rule.test_condition,
        pr_api_review_num: default_review_rule.api_review_condition,
        default_assigns: {
          assigner_ids: default_review_rule.assigners.pluck(:user_id),
          tester_ids: default_review_rule.testers.pluck(:user_id),
          api_reviewer_ids: default_review_rule.api_reviewers.pluck(:user_id)
        }
      })
    else
      data = base_data.merge({
        pr_assign_num: repo.repo_info.pr_assign_num,
        pr_test_num: repo.repo_info.pr_test_num,
        pr_api_review_num: repo.repo_info.pr_api_review_num,
        default_assigns: {
          assigner_ids: repo.default_assigns.assigners.pluck(:user_id),
          tester_ids: repo.default_assigns.testers.pluck(:user_id),
          api_reviewer_ids: repo.default_assigns.api_reviewers.pluck(:user_id)
        }
      })
    end

    data
  end

  def repo_refs_data(repo)
    @repository ||= repo.repository
    if repo.empty_repo?
      return { default_branch: nil, branch_names: [], tag_names: [] }
    end
    branch_names = @repository.branch_names
    protection_rule_mapping = {}
    protected_branchs = repo.really_protected_branches_with_cache
    branch_names.each do |branch_name|
      if protected_branch = protected_branchs.find { |branch| branch.name == branch_name }
        protection_rule = protected_branch.current_protection_rule
        protection_rule_mapping[branch_name] = protection_rule.wildcard
      end
    end

    {
      default_branch: repo.default_branch,
      branch_names:,
      protection_rule_mapping:,
      tag_names: @repository.tag_names
    }
  end

  def repo_form_data(repo)
    only_private = repo.root && repo.root.visibility_private? && (current_user && !current_user.is_admin?)
    only_public = false
    @repository ||= repo.repository
    desc_msg = 'InnerSource is the establishment of a culture similar development. Internal personnel of the team can access the code and any other form of resources in this repository.'

    {
      languages: Repo.select_language_cache.map { |lang| { id: lang.id, name: lang.name } },
      status: [
        { name: t('setting.basic.repo_status_start'), value: Repo::START },
        { name: t('setting.basic.repo_status_stop'), value: Repo::STOP },
        { name: t('setting.basic.repo_status_close'), value: Repo::CLOSE }
      ],
      visibility: [
        {
          name: 'Private',
          desc: 'Non-repository members cannot access the code and any other information of private repositories',
          value: 'private',
          disabled: only_public
        },
        {
          name: 'Inner Source',
          desc: desc_msg,
          value: 'internal',
          disabled: only_public
        },
        {
          name: 'Public',
          desc: 'Anyone outside the team and anyone inside the team can access the code and any other form of resources of this repository',
          value: 'public',
          disabled: only_private
        }
      ],
      branch_names: @repository.has_visible_content? ? @repository.branch_names : [],

      repo_owner_name: repo.namespace.owner.display_name,
      unchangeable_creator: repo.namespace.personal? && repo.namespace.path == repo.creator.username,
      projects: ((repo.projects_with_cache.sort { |a, b| b.id <=> a.id } + @team.projects_by_user(current_user).order('id desc')).uniq.map do |p|
        project_base_data(p)
      end if @team)
    }
  end

  def repo_setting_data(repo)
    @repository ||= repo.repository
    in_fetch = (@wait_fork || @wait_fetch).present?

    attrs = %w[
                name path description homepage language status default_branch public
                can_comment tickets_enabled online_edit_enabled fork_enabled pull_requests_enabled
                forbid_force_push forbid_force_sync lang_id import_url wiki_enabled
                template_enabled
              ]
    repo_attrs_data = repo.attributes.slice(*attrs).symbolize_keys
    sync_repo = ForcedSynchronization.find_by_repo_id(repo.id)
    target = repo_attrs_data.merge(
      online_edit_enabled: repo.online_edit_enabled,
      lightweight_pr_enabled: repo.lightweight_pr_enabled?,
      security_hole_enabled: repo.security_hole_enabled?,
      pr_master_only: repo.pr_visible_to_master?,
      namespace_url: "#{get_host_url}/#{repo.namespace.complete_path}",

      in_fetch:,
      in_team: repo.in_team?,
      is_public: repo.visibility_public?,
      is_empty_repo: repo.empty_repo?,
      is_fork: repo.fork?,
      is_paid: repo.is_paid_team_repo?,
      can_readonly: repo.can_readonly?,
      forbid_md_catalog: repo.forbid_md_catalog?,
      can_update_ent_repo_open_source: repo.in_team? && can?(current_user, :open_source, repo),

      repo_creator: repo.creator.try(:username),
      project_ids: (repo.projects_ids_with_cache if @team),
      team_repo_path: (ProUrl.repo_page(team: @team, repo:) if @team),

      pr_make_ticket_complete: repo.pr_make_ticket_complete?,
      operating: {
        change_default_branch: !in_fetch && repo.repo_exist? && @repository.try(:branch_names).present?,
        set_property: {
          create_private_repo: repo.owner.can_create_private_repo?,
          can_close_source_repo: repo.namespace.can_close_source_repo?,
          only_private: !!(repo.root.try(:visibility_private?) && !current_user.is_admin?),
          only_public: false
        }
      }
    )
    if sync_repo.present?
      is_sync_pro = sync_repo.sync_type >= ForcedSynchronization::SYNC_REPO
      is_sync_wiki = sync_repo.sync_type == ForcedSynchronization::SYNC_REPO_AND_WIKI
      target = target.merge(sync_repo: is_sync_pro, sync_wiki: is_sync_wiki)
    end
    target
  end

  def user_dashboard_repo_list__db(user)
    repos = user.repos.without_team.started.sorted_by_push
    public_repos = repos.public_or_internal_only.page.per(5)
    private_repos = repos.private_only.page.per(5)
    limitted_search_repos = repos.includes(:namespace).limit(1000).map do |repo|
      {
          name: repo.display_name,
          fullname: repo.name_with_namespace,
          url: "/#{repo.path_with_namespace}"
      }
    end

    {
      public_repos:,
      private_repos:,
      limitted_search_repos:
    }
  end

  def pull_push_forbids_warning(action, forbids_map)
    return '' unless forbids_map[action.to_sym]

    team = @repo.team
    team_settings_path = if team.present?
      "<a tag='_blank' href=#{ProUrl.admin(team, scope: 'securities')}>team security settings<a/>"
                         else
      ''
                         end

    "#{('Access to %{type} has been disabled by team security settings. team administrators should go to [%{link}] to enable it.' % { type: action, link: team_settings_path })}"
  end

  def path_filename(path)
    path.split('/').last.split('.').first rescue path
  end

  def repo_seo_link
    return unless controller.is_a?(RepoResourceController)
    return unless @repo.is_a?(Repo)

    repo = @repo.root ? @repo.root : @repo
    return unless repo.persisted?

    tag(:link, rel: 'canonical', href: repo_url(repo))
  end

  def own_forked_repo
    return nil unless current_user
    return @own_forked_repo if defined?(@own_forked_repo)

    @own_forked_repo ||= Repo.find_forked_repos_from_namespace(@repo.id, current_user.username).first
  end

  def user_can_fork_repo
    return @user_can_fork_repo if defined?(@user_can_fork_repo)

    @user_can_fork_repo = @repo.fork_enabled? && can?(current_user, :fork_repo, @repo)
  end

  def repos_filter_path(search_params = {})
    search_sort = search_params[:sort] == '' ? '' : (search_params[:sort] || params[:sort])
    search_scope = search_params[:scope] == '' ? '' : (search_params[:scope] || params[:scope])
    search_state = search_params[:state] == '' ? '' : (search_params[:state] || params[:state])

    "?sort=#{search_sort}&scope=#{search_scope}&state=#{search_state}"
  end

  def lang_dot_color(lang)
    return '#94a3b8' unless lang
    require 'linguist'
    linguist_lang = Linguist::Language[lang.name.to_s] || Linguist::Language[lang.ident.to_s]
    linguist_lang&.color || '#94a3b8'
  end

  # Renders a smooth SVG sparkline for an array of daily push counts.
  # Shows a flat baseline when all counts are zero.
  def repo_push_sparkline(counts)
    counts = Array(counts)
    counts = Array.new(30, 0) if counts.blank?

    w, h, pad = 96, 28, 2
    max = counts.max.to_f

    n = counts.size
    pts = counts.each_with_index.map do |v, i|
      x = pad + (w - 2 * pad) * i.to_f / [n - 1, 1].max
      y = max.zero? ? (h / 2.0) : (h - pad - (h - 2 * pad) * (v / max))
      [x.round(2), y.round(2)]
    end

    # Build smooth cubic bezier path
    d = "M #{pts[0][0]},#{pts[0][1]}"
    pts.each_cons(2).with_index do |(p0, p1), i|
      prev = pts[i - 1] || p0
      next2 = pts[i + 2] || p1
      cp1x = (p0[0] + (p1[0] - prev[0]) / 6.0).round(2)
      cp1y = (p0[1] + (p1[1] - prev[1]) / 6.0).round(2)
      cp2x = (p1[0] - (next2[0] - p0[0]) / 6.0).round(2)
      cp2y = (p1[1] - (next2[1] - p0[1]) / 6.0).round(2)
      d += " C #{cp1x},#{cp1y} #{cp2x},#{cp2y} #{p1[0]},#{p1[1]}"
    end

    tag.svg(width: w, height: h, viewBox: "0 0 #{w} #{h}",
            class: 'overflow-visible', fill: 'none',
            xmlns: 'http://www.w3.org/2000/svg') do
      tag.path(d: d, stroke: '#3fb950', 'stroke-width': '1.5',
               'stroke-linejoin': 'round', 'stroke-linecap': 'round',
               fill: 'none')
    end
  end
end
