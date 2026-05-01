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
    contributors:  'ri-group-line',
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
    translate:     'ri-translate-2',
    language:      'ri-earth-line',
    # ui controls
    add:           'ri-add-line',
    edit:          'ri-pencil-line',
    delete:        'ri-delete-bin-line',
    search:        'ri-search-line',
    chevron_down:  'ri-arrow-down-s-line',
    chevron_left:  'ri-skip-left-line',
    chevron_right: 'ri-skip-right-line',
    # time / misc
    calendar:      'ri-calendar-line'
  }.freeze

  def remix_icon(key, extra_class: '')
    icon_class = REMIX_ICONS.fetch(key.to_sym, key.to_s)
    classes = [ icon_class, extra_class ].reject(&:blank?).join(' ')
    content_tag(:i, '', class: classes)
  end
end
