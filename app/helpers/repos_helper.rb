# encoding: utf-8

module ReposHelper
  REPO_NAV_ACTIVE   = 'repo-nav-tab repo-nav-tab-active'
  REPO_NAV_INACTIVE = 'repo-nav-tab'

  SETTINGS_NAV_ACTIVE   = 'repo-settings-nav-item selected-tab'
  SETTINGS_NAV_INACTIVE = 'repo-settings-nav-item'

  def repo_nav_tab_class(tab)
    active = case tab
             when :code          then %w[repos trees blobs branches commits tags diffs releases].include?(controller_name)
             when :issues        then controller_name == 'repo_issues'
             when :compare       then controller_name == 'diffs'
             when :pull_requests then %w[pull_requests repo_pull_requests].include?(controller_name)
             when :wiki          then controller_name == 'wikis'
             when :insights      then controller_name == 'insights'
             when :settings      then controller_name == 'repo_settings'
             end
    active ? REPO_NAV_ACTIVE : REPO_NAV_INACTIVE
  end

  # First repo settings page the user may open, or nil when none. #setting
  # covers the general pages; webhook / deploy_key / lfs have their own bits.
  def repo_settings_entry_path(repo, namespace, repo_path)
    if can?(current_user, :setting, repo)
      repo_settings_basic_path(namespace, repo_path)
    elsif can?(current_user, :lfs, repo)
      repo_settings_lfs_files_path(namespace, repo_path)
    elsif can?(current_user, :deploy_key, repo)
      repo_settings_deploy_keys_path(namespace, repo_path)
    elsif can?(current_user, :webhook, repo)
      repo_settings_web_hooks_path(namespace, repo_path)
    end
  end

  def settings_nav_item_class(section)
    active = case section
             when :basic         then action_name == 'basic'
             when :features      then action_name == 'features'
             when :members       then action_name == 'members'
             when :branch_protection then %w[branch_protection edit_branch_protection create_branch_protection update_branch_protection].include?(action_name)
             when :danger        then action_name == 'danger_zone'
             when :rules         then action_name == 'push_rules'
             when :readonly_files then action_name == 'readonly_files'
             when :lfs_files    then action_name == 'lfs_files'
             when :deploy_keys   then action_name == 'deploy_keys'
             when :web_hooks     then %w[web_hooks edit_web_hook web_hook_deliveries].include?(action_name)
             end
    active ? SETTINGS_NAV_ACTIVE : SETTINGS_NAV_INACTIVE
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
