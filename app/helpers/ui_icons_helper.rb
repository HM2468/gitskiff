module UiIconsHelper
  REMIX_ICONS = {
    # navigation / repo
    repos:         'ri-git-repository-fill',
    repo:          'ri-git-repository-line',
    prs:           'ri-git-pull-request-fill',
    pr:            'ri-git-pull-request-line',
    code:          'ri-code-s-slash-line',
    wiki:          'ri-book-open-line',
    insights:      'ri-bar-chart-line',
    branch:        'ri-git-branch-line',
    commit:        'ri-git-commit-line',
    tag:           'ri-price-tag-3-line',
    release:       'ri-rocket-line',
    people:        'ri-group-line',
    tickets:       'ri-survey-fill',
    ticket:        'ri-list-check',
    ticket_done:   'ri-task-line',
    issue:         'ri-record-circle-line',
    teams:         'ri-group-fill',
    feed:          'ri-pulse-line',
    inbox:         'ri-inbox-line',
    # user / account
    user:          'ri-user-line',
    settings:      'ri-settings-3-line',
    sign_out:      'ri-logout-box-r-line',
    lock:          'ri-lock-line',
    key:           'ri-key-line',
    translate:     'ri-translate-2',
    language:      'ri-earth-line',
    # ui controls
    add:           'ri-add-line',
    add_large:     'ri-add-large-line',
    edit:          'ri-pencil-line',
    delete:        'ri-delete-bin-line',
    search:        'ri-search-line',
    close:         'ri-close-line',
    check:         'ri-check-line',
    copy:          'ri-file-copy-line',
    upload:        'ri-upload-line',
    arrow_up:      'ri-arrow-up-line',
    arrow_left:    'ri-arrow-left-line',
    arrow_right:   'ri-arrow-right-line',
    chevron_down:  'ri-arrow-down-s-line',
    chevron_right_s: 'ri-arrow-right-s-line',
    chevron_left:  'ri-skip-left-line',
    chevron_right: 'ri-skip-right-line',
    # files
    file:          'ri-file-text-line',
    file_code:     'ri-file-code-line',
    file_binary:   'ri-file-binary-line',
    file_warning:  'ri-file-warning-line',
    file_search:   'ri-file-search-line',
    file_copy:     'ri-file-copy-line',
    folder:        'ri-folder-line',
    folder_fill:   'ri-folder-fill',
    home:          'ri-home-3-line',
    hard_drive:    'ri-hard-drive-line',
    # misc
    project:       'ri-layout-grid-line',
    markdown:      'ri-markdown-line',
    link:          'ri-link',
    webhook:       'ri-webhook-line',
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
    sidebar_unfold: 'ri-sidebar-unfold-line',
    sidebar_fold:   'ri-sidebar-fold-line'
  }.freeze

  SVG_ICONS = {
    repo_push:  'M2 2.5A2.5 2.5 0 0 1 4.5 0h8.75a.75.75 0 0 1 .75.75v3.5a.75.75 0 0 1-1.5 0V1.5h-8a1 1 0 0 0-1 1v6.708A2.493 2.493 0 0 1 4.5 9h2.25a.75.75 0 0 1 0 1.5H4.5a1 1 0 0 0 0 2h4.75a.75.75 0 0 1 0 1.5H4.5A2.5 2.5 0 0 1 2 11.5Zm12.23 7.79h-.001l-1.224-1.224v6.184a.75.75 0 0 1-1.5 0V9.066L10.28 10.29a.75.75 0 0 1-1.06-1.061l2.505-2.504a.75.75 0 0 1 1.06 0L15.29 9.23a.751.751 0 0 1-.018 1.042.751.751 0 0 1-1.042.018Z',
    diff_fold:   'M10.896 2H8.75V.75a.75.75 0 0 0-1.5 0V2H5.104a.25.25 0 0 0-.177.427l2.896 2.896a.25.25 0 0 0 .354 0l2.896-2.896A.25.25 0 0 0 10.896 2ZM8.75 15.25a.75.75 0 0 1-1.5 0V14H5.104a.25.25 0 0 1-.177-.427l2.896-2.896a.25.25 0 0 1 .354 0l2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25Zm-6.5-6.5a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z',
    diff_unfold: 'm8.177.677 2.896 2.896a.25.25 0 0 1-.177.427H8.75v1.25a.75.75 0 0 1-1.5 0V4H5.104a.25.25 0 0 1-.177-.427L7.823.677a.25.25 0 0 1 .354 0ZM7.25 10.75a.75.75 0 0 1 1.5 0V12h2.146a.25.25 0 0 1 .177.427l-2.896 2.896a.25.25 0 0 1-.354 0l-2.896-2.896A.25.25 0 0 1 5.104 12H7.25v-1.25Zm-5-2a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM6 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 6 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5ZM12 8a.75.75 0 0 1-.75.75h-.5a.75.75 0 0 1 0-1.5h.5A.75.75 0 0 1 12 8Zm2.25.75a.75.75 0 0 0 0-1.5h-.5a.75.75 0 0 0 0 1.5h.5Z'
  }.freeze

  def svg_icon(key, size: 16, extra_class: '', **html_attrs)
    paths = SVG_ICONS.fetch(key.to_sym)
    classes = [ 'flex-shrink-0 fill-current', extra_class ].reject(&:blank?).join(' ')
    content_tag(:svg, aria_hidden: true, height: size, width: size,
                viewBox: "0 0 #{size} #{size}", class: classes, **html_attrs) do
      Array(paths).map { |d| content_tag(:path, '', d:) }.join.html_safe
    end
  end

  def remix_icon(key, extra_class: '', **html_attrs)
    icon_class = REMIX_ICONS.fetch(key.to_sym, key.to_s)
    classes = [ icon_class, extra_class ].reject(&:blank?).join(' ')
    content_tag(:i, '', class: classes, **html_attrs)
  end
end
