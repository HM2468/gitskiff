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
    building:      'ri-building-line'
  }.freeze

  def remix_icon(key, extra_class: '', **html_attrs)
    icon_class = REMIX_ICONS.fetch(key.to_sym, key.to_s)
    classes = [ icon_class, extra_class ].reject(&:blank?).join(' ')
    content_tag(:i, '', class: classes, **html_attrs)
  end
end
