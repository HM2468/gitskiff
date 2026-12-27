module UiIconsHelper
  REMIX_ICONS = {
    # navigation / repo
    menu:          'ri-menu-fill',
    repos:         'ri-git-repository-fill',
    repo:          'ri-git-repository-line',
    resources:     'ri-apps-2-fill',
    workspaces:    'ri-dashboard-fill',
    prs:           'ri-git-pull-request-fill',
    pr:            'ri-git-pull-request-line',
    pr_fill:       'ri-git-pull-request-fill',
    pr_closed:     'ri-git-close-pull-request-fill',
    revert:        'ri-arrow-go-back-line',
    pr_draft:      'ri-git-pr-draft-line',
    code:          'ri-code-s-slash-line',
    cicd:          'ri-infinity-line',
    api_docs:      'ri-code-box-fill',
    kb_fill:        'ri-book-open-fill',
    insights:      'ri-bar-chart-line',
    traffic:       'ri-line-chart-line',
    branch:        'ri-git-branch-line',
    commit:        'ri-git-commit-line',
    repo_commits:  'ri-git-repository-commits-line',
    tag:           'ri-price-tag-3-line',
    release:       'ri-rocket-line',
    archive:       'ri-archive-line',
    people:        'ri-group-line',
    tickets:       'ri-survey-fill',
    ticket:        'ri-list-check',
    tickets_all:   'ri-list-check-3',
    tickets_mine:  'ri-user-heart-line',
    tickets_assigned: 'ri-user-follow-line',
    tickets_created:  'ri-add-circle-line',
    ticket_done:   'ri-task-line',
    issue:         'ri-record-circle-line',
    category_issue: 'ri-record-circle-line',
    information:  'ri-information-line',
    # ticket types (system presets)
    type_issue:    'ri-issues-line',
    type_bug:      'ri-bug-line',
    type_feature:  'ri-bard-line',
    type_vulnerability: 'ri-shield-flash-line',
    type_chore:    'ri-hammer-line',
    type_repo_issue: 'ri-git-repository-line',
    teams:         'ri-group-fill',
    team:          'ri-team-fill',
    team_line:     'ri-team-line',
    namespace:     'ri-organization-chart',
    feed:          'ri-pulse-line',
    notification:  'ri-notification-3-fill',
    inbox:         'ri-inbox-line',
    mention:       'ri-at-line',
    inbox_mention:       'ri-at-line',
    inbox_participating: 'ri-user-follow-line',
    inbox_unread:        'ri-mail-unread-line',
    unsubscribe:         'ri-mail-forbid-line',
    mark_read:           'ri-check-double-line',
    mute:                'ri-notification-off-line',
    unmute:              'ri-notification-3-line',
    # user / account
    user:          'ri-user-line',
    user_received: 'ri-user-received-2-fill',
    settings:      'ri-settings-3-line',
    settings_fill: 'ri-settings-3-fill',
    setting_roles:      'ri-shield-user-line',
    setting_priorities: 'ri-flag-line',
    setting_states:     'ri-flow-chart',
    setting_types:      'ri-shapes-line',
    setting_templates:  'ri-file-copy-2-line',
    sign_out:      'ri-logout-box-r-line',
    lock:          'ri-lock-line',
    globe:         'ri-global-line',
    key:           'ri-key-line',
    ssh_key:       'ri-key-2-line',
    gpg_key:       'ri-shield-keyhole-line',
    account:       'ri-user-6-line',
    notification_line: 'ri-notification-3-line',
    email:         'ri-mail-line',
    password:      'ri-lock-password-line',
    apps:          'ri-apps-2-line',
    mcp:           'ri-robot-2-line',
    translate:     'ri-translate-2',
    language:      'ri-earth-line',
    theme:         'ri-palette-line',
    # ui controls
    add:           'ri-add-line',
    add_large:     'ri-add-large-line',
    edit:          'ri-pencil-line',
    delete:        'ri-delete-bin-line',
    view:          'ri-eye-line',
    search:        'ri-search-line',
    close:         'ri-close-line',
    check:         'ri-check-line',
    copy:          'ri-file-copy-line',
    upload:        'ri-upload-line',
    download:      'ri-download-line',
    swap:          'ri-arrow-left-right-line',
    arrow_up:      'ri-arrow-up-line',
    back_to_top:   'ri-arrow-up-double-line',
    arrow_down:    'ri-arrow-down-line',
    arrow_left:    'ri-arrow-left-line',
    arrow_right:   'ri-arrow-right-line',
    chevron_down:  'ri-arrow-down-s-fill',
    chevron_right_s: 'ri-arrow-right-s-line',
    breadcrumb_separator: 'ri-arrow-right-double-line',
    chevron_left:  'ri-skip-left-line',
    chevron_right: 'ri-skip-right-line',
    # files
    file:          'ri-file-text-line',
    file_code:     'ri-file-code-line',
    file_blame:    'ri-file-user-line',
    file_lock:     'ri-file-lock-line',
    file_binary:   'ri-file-binary-line',
    file_warning:  'ri-file-warning-line',
    file_search:   'ri-file-search-line',
    code_search:   'ri-menu-search-line',
    file_copy:     'ri-file-copy-line',
    file_add:      'ri-file-add-line',
    file_diff:     'ri-file-list-2-line',
    file_damage:   'ri-file-damage-line',
    folder:        'ri-folder-line',
    folder_fill:   'ri-folder-fill',
    text_wrap:     'ri-text-wrap',
    home:          'ri-home-3-line',
    home_fill:     'ri-home-3-fill',
    hard_drive:    'ri-hard-drive-line',
    repo_size:     'ri-folder-cloud-line',
    queue:          'ri-stack-line',
    # misc
    markdown:      'ri-markdown-line',
    link:          'ri-link',
    external_link: 'ri-external-link-line',
    guide:         'ri-book-marked-line',
    manual:        'ri-booklet-fill',
    terminal:       'ri-terminal-box-line',
    webhook:       'ri-webhook-line',
    history:       'ri-history-line',
    redeliver:     'ri-refresh-line',
    feature:       'ri-function-line',
    image:         'ri-image-line',
    list_ul:       'ri-list-unordered',
    list_ol:       'ri-list-ordered',
    checkbox:      'ri-checkbox-line',
    gift:          'ri-gift-line',
    error_warning: 'ri-error-warning-line',
    # time / misc
    calendar:      'ri-calendar-line',
    # repo list
    star:          'ri-star-line',
    star_fill:     'ri-star-fill',
    building:      'ri-building-line',
    expand:        'ri-expand-diagonal-line',
    sidebar_unfold:   'ri-sidebar-unfold-line',
    sidebar_fold:     'ri-sidebar-fold-line',
    fullscreen:       'ri-fullscreen-line',
    fullscreen_exit:  'ri-fullscreen-exit-line',
    diagram_zoom_in:  'ri-add-line',
    diagram_zoom_out: 'ri-subtract-line',
    diagram_fit:      'ri-focus-mode',
    info:             'ri-information-line',
    check_circle:     'ri-checkbox-circle-line',
    # Ticket phases (TicketPhasesHelper): one fixed shape per phase
    phase_not_started: 'ri-checkbox-blank-circle-line',
    phase_progressing: 'ri-progress-4-line',
    phase_resolved:    'ri-checkbox-circle-line',
    phase_rejected:    'ri-forbid-line',
    error:            'ri-close-circle-line',
    # CI/CD check states (CicdHelper#cicd_state_icon)
    check_running:    'ri-loader-4-line',
    check_neutral:    'ri-indeterminate-circle-line',
    attachment:       'ri-attachment-2',
    more:             'ri-more-2-fill',
    sub_ticket:       'ri-corner-down-right-line',
    tree_expand:      'ri-arrow-right-s-fill',
    restore:          'ri-arrow-go-back-line',
    recycle_bin:      'ri-delete-bin-6-line',
    sprint_start:     'ri-play-circle-line',
    sprint_planned:   'ri-calendar-check-fill',
    sprint_complete:  'ri-flag-line',
    sprint_planning:  'ri-drag-drop-line',
    kb_folder:        'ri-folder-3-line',
    kb_doc:           'ri-file-text-line',
    kb_attachment:    'ri-attachment-2',
    kb_all:           'ri-book-shelf-line',
    kb_draft:         'ri-draft-line',
    time_line:        'ri-time-line',
    comment:          'ri-chat-3-line',
    subtract_line:    'ri-subtract-line',
    # PR operate-log timeline
    merge:            'ri-git-merge-line',
    repeat:           'ri-restart-line',
    user_add:         'ri-user-add-line',
    user_remove:      'ri-user-unfollow-line',
    # team members
    user_blocked:     'ri-forbid-line',
    user_role:        'ri-shield-user-line',
    unlock:           'ri-lock-unlock-line'
  }.freeze

  SVG_ICONS = {
    repo_push:  { d: 'M2 2.5A2.5 2.5 0 0 1 4.5 0h8.75a.75.75 0 0 1 .75.75v3.5a.75.75 0 0 1-1.5 0V1.5h-8a1 1 0 0 0-1 1v6.708A2.493 2.493 0 0 1 4.5 9h2.25a.75.75 0 0 1 0 1.5H4.5a1 1 0 0 0 0 2h4.75a.75.75 0 0 1 0 1.5H4.5A2.5 2.5 0 0 1 2 11.5Zm12.23 7.79h-.001l-1.224-1.224v6.184a.75.75 0 0 1-1.5 0V9.066L10.28 10.29a.75.75 0 0 1-1.06-1.061l2.505-2.504a.75.75 0 0 1 1.06 0L15.29 9.23a.751.751 0 0 1-.018 1.042.751.751 0 0 1-1.042.018Z' },
    diff_fold:  { d: 'M10.896 2H8.75V.75a.75.75 0 0 0-1.5 0V2H5.104a.25.25 0 0 0-.177.427l2.896 2.896a.25.25 0 0 0 .354 0l2.896-2.896A.25.25 0 0 0 10.896 2ZM8.75 15.25a.75.75 0 0 1-1.5 0V14H5.104a.25.25 0 0 1-.177-.427l2.896-2.896a.25.25 0 0 1 .354 0l2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25Zm-6.5-6.5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z' },
    diff_unfold: { d: 'm8.177.677 2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25a.75.75 0 0 1-1.5 0V4H5.104a.25.25 0 0 1-.177-.427L7.823.677a.25.25 0 0 1 .354 0ZM7.25 10.75a.75.75 0 0 1 1.5 0V12h2.146a.25.25 0 0 1 .177.427l-2.896 2.896a.25.25 0 0 1-.354 0l-2.896-2.896A.25.25 0 0 1 5.104 12H7.25v-1.25Zm-5-2a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z' },
    ticket:      { d: 'M768.256 896A255.744 255.744 0 0 0 1024 640.256v-512.512A255.744 255.744 0 0 0 768.256-128H255.744A255.744 255.744 0 0 0 0 127.744V640.256A255.744 255.744 0 0 0 255.744 896z m0-64H255.744a191.744 191.744 0 0 1-191.36-180.48L64 640.256v-512.512c0-102.144 79.808-185.6 180.48-191.36l11.264-0.384h512.512c102.144 0 185.6 79.808 191.36 180.48l0.384 11.264V640.256c0 102.144-79.808 185.6-180.48 191.36z m-463.36-467.008c64 0 116.032-51.968 116.032-115.968s-52.032-116.032-116.032-116.032-115.968 52.032-115.968 116.032 51.968 115.968 115.968 115.968z m0-64a52.032 52.032 0 1 1 0-104.064 52.032 52.032 0 0 1 0 104.064z m503.424-16c15.872 0 28.864-16.064 28.864-35.968s-12.992-36.032-28.864-36.032H578.176c-15.872 0-28.864 16.128-28.864 36.032s12.992 35.968 28.864 35.968zM422.336 659.84a32 32 0 0 0 45.248-45.184L316.224 464.512a31.872 31.872 0 0 0-45.248 0L195.968 539.52a31.872 31.872 0 0 0 0 45.184 32 32 0 0 0 45.312 0l52.288-52.288z m386.176-78.72c15.872 0 28.864-16 28.864-35.968s-12.992-35.968-28.864-35.968H578.432c-16 0-28.928 16.064-28.928 35.968s12.992 36.032 28.864 36.032z', view_box: '0 0 1024 1024', transform: 'translate(0,896) scale(1,-1)' },
    ticketfill:  { d: 'M768.256 896A255.744 255.744 0 0 0 1024 640.256v-512.512A255.744 255.744 0 0 0 768.256-128H255.744A255.744 255.744 0 0 0 0 127.744V640.256A255.744 255.744 0 0 0 255.744 896z m-463.36-531.008c64 0 116.032-51.968 116.032-115.968s-52.032-116.032-116.032-116.032-115.968 52.032-115.968 116.032 51.968 115.968 115.968 115.968z m0-64a52.032 52.032 0 1 1 0-104.064 52.032 52.032 0 0 1 0 104.064z m503.424-16c15.872 0 28.864-16.064 28.864-35.968s-12.992-36.032-28.864-36.032H578.176c-15.872 0-28.864 16.128-28.864 36.032s12.992 35.968 28.864 35.968zM422.336 659.84a32 32 0 0 0 45.248-45.184L316.224 464.512a31.872 31.872 0 0 0-45.248 0L195.968 539.52a31.872 31.872 0 0 0 0 45.184 32 32 0 0 0 45.312 0l52.288-52.288z m386.176-78.72c15.872 0 28.864-16 28.864-35.968s-12.992-35.968-28.864-35.968H578.432c-16 0-28.928 16.064-28.928 35.968s12.992 36.032 28.864 36.032z', view_box: '0 0 1024 1024', transform: 'translate(0,896) scale(1,-1)', fill_rule: 'evenodd' }
  }.freeze

  def svg_icon(key, size: 16, extra_class: '', **html_attrs)
    entry = SVG_ICONS.fetch(key.to_sym)
    paths = Array(entry[:d])
    view_box = entry[:view_box] || "0 0 #{size} #{size}"
    transform = entry[:transform]
    fill_rule = entry[:fill_rule]
    classes = [ 'flex-shrink-0 fill-current', extra_class ].reject(&:blank?).join(' ')
    content_tag(:svg, aria_hidden: true, height: size, width: size,
                viewBox: view_box, class: classes, **html_attrs) do
      inner = paths.map { |d| content_tag(:path, '', d:) }.join.html_safe
      g_attrs = {}
      g_attrs[:transform] = transform if transform
      g_attrs['fill-rule'] = fill_rule if fill_rule
      g_attrs.any? ? content_tag(:g, inner, **g_attrs) : inner
    end
  end

  # Keys drawn from our own SVG file instead of the icon font
  SVG_ASSET_ICONS = { compare: 'icons/compare.svg' }.freeze

  def remix_icon(key, extra_class: '', **html_attrs)
    # 1em: sized and colored by the surrounding text, like a font glyph
    if (asset = SVG_ASSET_ICONS[key.to_sym])
      return inline_svg_asset(asset, size: '1em', extra_class:, **html_attrs)
    end

    icon_class = REMIX_ICONS.fetch(key.to_sym, key.to_s)
    classes = [ icon_class, extra_class ].reject(&:blank?).join(' ')
    content_tag(:i, '', class: classes, **html_attrs)
  end

  # Inlines an SVG file from app/assets/images so its `fill="currentColor"`
  # paths pick up the surrounding text color, the way remix_icon/svg_icon do.
  # An <img> tag can't do this — the browser treats its SVG as an opaque
  # bitmap, so this reads the file and injects the raw markup instead.
  def inline_svg_asset(logical_path, size: 16, extra_class: '', **html_attrs)
    asset = Rails.application.assets.load_path.find(logical_path)
    raise ArgumentError, "SVG asset not found: #{logical_path}" unless asset

    doc = Nokogiri::XML(asset.content) { |cfg| cfg.noblanks }
    svg = doc.at_css('svg')
    classes = [ 'flex-shrink-0', extra_class ].reject(&:blank?).join(' ')
    svg['class'] = classes
    svg['height'] = size.to_s
    svg['width'] = size.to_s
    svg['aria-hidden'] = 'true'
    html_attrs.each { |k, v| svg[k.to_s.tr('_', '-')] = v.to_s }
    svg.to_html.html_safe
  end
end
