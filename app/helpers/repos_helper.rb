# encoding: utf-8

module ReposHelper
  REPO_NAV_ACTIVE   = 'repo-nav-tab repo-nav-tab-active'
  REPO_NAV_INACTIVE = 'repo-nav-tab'

  SETTINGS_NAV_ACTIVE   = 'repo-settings-nav-item selected-tab'
  SETTINGS_NAV_INACTIVE = 'repo-settings-nav-item'

  # The ticket tab of a repository: Tickets for a team repository (its bound
  # team tickets), Issues for a personal one
  def repo_tickets_tab_label(repo)
    repo.team_scoped? ? t('repos.nav.tickets') : t('repos.nav.issues')
  end

  # Name of a repository access level (a RepoMember level integer, as
  # User#repo_access_level and TeamRole#repo_access_level hold it)
  def repo_access_level_label(level)
    t("repos.settings.members.access_levels.#{RepoMember.access_levels.key(level)}")
  end

  # Options of the repo list's My role filter ([value, label, count]) out of
  # { RepoMember level => count }: every repository first, then the roles the
  # viewer holds, highest first. The level selected in the URL stays listed
  # when no repository holds it any more, so the trigger keeps showing the
  # active filter
  def repo_role_filter_options(role_counts, selected: nil)
    levels = (role_counts.keys | [ RepoMember.access_levels[selected.to_s] ]).compact
                        .reject { |level| level <= RepoMember::NO_ACCESS }
                        .sort_by { |level| -level }
    every = [ '', t('repos.list.my_role.all'), role_counts.values.sum ]
    held  = levels.map { |level| [ RepoMember.access_levels.key(level), repo_access_level_label(level), role_counts[level].to_i ] }
    [ every, *held ]
  end

  def repo_nav_tab_class(tab)
    active = case tab
             when :code          then %w[repos trees blobs branches commits tags diffs releases].include?(controller_name)
             when :issues        then controller_name == 'repo_issues'
             when :compare       then controller_name == 'diffs'
             when :pull_requests then %w[pull_requests repo_pull_requests].include?(controller_name)
             when :insights      then controller_name == 'insights'
             when :cicd          then controller_name == 'repo_cicd'
             when :settings      then %w[repo_settings repo_cicd_settings].include?(controller_name)
             end
    active ? REPO_NAV_ACTIVE : REPO_NAV_INACTIVE
  end

  # First repo settings page the user may open, or nil when none: every
  # settings page needs Repo Admin and above (RepoPolicy#setting!)
  def repo_settings_entry_path(repo, namespace, repo_path)
    return unless can?(current_user, :setting, repo)

    repo_settings_basic_path(namespace, repo_path)
  end

  def settings_nav_item_class(section)
    active = case section
             when :basic         then action_name == 'basic'
             when :features      then action_name == 'features'
             when :members       then %w[members roles].include?(action_name)
             when :branch_protection then %w[branch_protection edit_branch_protection create_branch_protection update_branch_protection].include?(action_name)
             when :danger        then action_name == 'danger_zone'
             when :rules         then action_name == 'push_rules'
             when :readonly_files then action_name == 'readonly_files'
             when :lfs_files    then action_name == 'lfs_files'
             when :deploy_keys   then action_name == 'deploy_keys'
             when :web_hooks     then %w[web_hooks web_hook web_hook_deliveries].include?(action_name)
             when :cicd          then controller_name == 'repo_cicd_settings'
             end
    active ? SETTINGS_NAV_ACTIVE : SETTINGS_NAV_INACTIVE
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
      x = pad + (w - 2 * pad) * i.to_f / [ n - 1, 1 ].max
      y = max.zero? ? (h / 2.0) : (h - pad - (h - 2 * pad) * (v / max))
      [ x.round(2), y.round(2) ]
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
      tag.path(d:, stroke: '#3fb950', 'stroke-width': '1.5',
               'stroke-linejoin': 'round', 'stroke-linecap': 'round',
               fill: 'none')
    end
  end
end
