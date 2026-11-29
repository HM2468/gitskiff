module OperateLogs::PullRequestHelper
  AC = OperateLogs::ActionCode

  # Built from AC directly rather than the OperateLog:: aliases — several of
  # those aliases (ADD_LABEL, REMOVE_LABEL, UPDATE_TITLE) actually point at
  # the Ticket action codes of the same name, not the PR ones, since OperateLog
  # only defines one alias per name and the ticket helper claimed it first.
  ICON_MAP = {
    AC::PR_SET_REVIEWER             => :user_add,
    AC::PR_SET_CODEOWNER            => :user_add,
    AC::PR_SET_CODEOWNER_WITH_ASSIGN => :user_add,
    AC::PR_UNSET_REVIEWER           => :user_remove,
    AC::PR_UNSET_CODEOWNER          => :user_remove,
    AC::PR_MERGE                    => :merge,
    AC::PR_REOPEN                   => :repeat,
    AC::PR_ADD_BLOCK_PR             => :branch,
    AC::PR_REMOVE_BLOCK_PR          => :branch,
    AC::PR_CLOSE                    => :close,
    AC::PR_CHECK_PASS               => :check_circle,
    AC::PR_FORCE_CHECK_PASS         => :check_circle,
    AC::PR_CHECK_OVER               => :check_circle,
    AC::PR_REVIEW_CHANGES_REQUESTED  => :edit,
    AC::PR_REVIEW_COMMENTED          => :comment,
    AC::PR_PUSH_CODE                => :repo_push,
    AC::PR_FORCE_PUSH_CODE          => :repo_push,
    AC::PR_ADD_LABEL                => :tag,
    AC::PR_REMOVE_LABEL             => :tag,
    AC::PR_CHANGE_DRAFT             => :kb_draft,
    AC::PR_CANCEL_DRAFT             => :kb_draft,
    AC::PR_LINK_TICKET              => :link,
    AC::PR_UNLINK_TICKET            => :link,
    AC::PR_RESET_REVIEWER_RESULT    => :repeat,
    AC::PR_DISMISS_REVIEW           => :user_remove,
    AC::PR_CHANGE_TITLE             => :edit,
    AC::PR_CHANGE_BODY              => :edit,
    AC::PR_CHANGE_TARGET_BRANCH     => :branch
  }.freeze

  def pr_operate_log_icon_helper(log)
    ICON_MAP.fetch(log.state_type, :edit)
  end

  # log.user is the actor recorded by OperateLogs::Writers (base_attrs sets
  # user_id, never operated_by_id — this helper must not read operated_by).
  def pr_operate_log_helper(log, team: nil, viewer: nil, from_team: nil)
    actor  = log.user
    viewer ||= current_user

    build_user_link = -> do
      user_link_for(actor, log.metadata&.dig('reviewer_name'), team)
    end

    # For reviewer/codeowner assignment logs, log.user is who performed the
    # action; the assigned/removed reviewer is after_change_id/reviewer_name
    # (see PrReviewable#add_reviewer, CodeOwnerDutyHolder#add_code_owner) —
    # score/after_change_value is never actually set on these, so there's no
    # real role distinction to render, just the two distinct people involved.
    build_subject_link = -> do
      subject = User.find_by(id: log.after_change_id)
      user_link_for(subject, log.metadata&.dig('reviewer_name'), team)
    end

    case log.state_type
    when AC::PR_SET_REVIEWER
      t('repos.pull_requests.operate_log.assigned_reviewer_html', user_link: build_user_link.call, subject_link: build_subject_link.call)
    when AC::PR_UNSET_REVIEWER
      t('repos.pull_requests.operate_log.unassigned_reviewer_html', user_link: build_user_link.call, subject_link: build_subject_link.call)
    when AC::PR_SET_CODEOWNER_WITH_ASSIGN
      t('repos.pull_requests.operate_log.assigned_codeowner_html', user_link: build_user_link.call, subject_link: build_subject_link.call)
    when AC::PR_SET_CODEOWNER
      t('repos.pull_requests.operate_log.set_codeowner_html', user_link: build_user_link.call, subject_link: build_subject_link.call, codeowner: log_codeowner)
    when AC::PR_UNSET_CODEOWNER
      t('repos.pull_requests.operate_log.unset_codeowner_html', user_link: build_user_link.call, subject_link: build_subject_link.call, codeowner: log_codeowner)
    when AC::PR_MERGE
      merge_method = log.metadata&.dig('merge_method')
      if merge_method.present?
        t('repos.pull_requests.operate_log.merged_with_method', user_link: build_user_link.call, method: merge_method_label(merge_method))
      else
        t('repos.pull_requests.operate_log.merged', user_link: build_user_link.call)
      end
    when AC::PR_CLOSE
      t('repos.pull_requests.operate_log.closed', user_link: build_user_link.call)
    when AC::PR_REOPEN
      t('repos.pull_requests.operate_log.reopened', user_link: build_user_link.call, suffix: operate_log_push_code_help(log.metadata&.dig('reset_states')))
    when AC::PR_CHECK_PASS
      score = log.after_change_value
      if score.to_i.zero?
        t('repos.pull_requests.operate_log.review_approved_html', user_link: build_user_link.call)
      else
        role, operator = get_role_msg(score)
        t('repos.pull_requests.operate_log.review_passed_scored_html', user_link: build_user_link.call, role:, operator:, score: score.to_i.abs)
      end
    when AC::PR_REVIEW_CHANGES_REQUESTED
      t('repos.pull_requests.operate_log.review_changes_requested_html', user_link: build_user_link.call)
    when AC::PR_REVIEW_COMMENTED
      t('repos.pull_requests.operate_log.review_commented_html', user_link: build_user_link.call)
    when AC::PR_FORCE_CHECK_PASS
      t('repos.pull_requests.operate_log.all_approved_html', user_link: build_user_link.call)
    when AC::PR_CHECK_OVER
      score = log.after_change_value
      if score.nil?
        t('repos.pull_requests.operate_log.review_completed_html', user_link: build_user_link.call)
      else
        role, operator = get_role_msg(score, AC::PR_CHECK_OVER)
        t('repos.pull_requests.operate_log.review_completed_scored_html', user_link: build_user_link.call, role:, operator:, score: score.to_i.abs)
      end
    when AC::PR_CHANGE_DRAFT
      t('repos.pull_requests.operate_log.set_as_draft_html', user_link: build_user_link.call)
    when AC::PR_CANCEL_DRAFT
      t('repos.pull_requests.operate_log.cancel_draft_html', user_link: build_user_link.call)
    when AC::PR_ADD_BLOCK_PR
      t('repos.pull_requests.operate_log.block_added_html', user_link: build_user_link.call, pr_ref: block_pr_ref(log))
    when AC::PR_REMOVE_BLOCK_PR
      t('repos.pull_requests.operate_log.block_removed_html', user_link: build_user_link.call, pr_ref: block_pr_ref(log))
    when AC::PR_CHANGE_TITLE
      t('repos.pull_requests.operate_log.updated_title_html', user_link: build_user_link.call)
    when AC::PR_CHANGE_BODY
      t('repos.pull_requests.operate_log.updated_description_html', user_link: build_user_link.call)
    when AC::PR_CHANGE_TARGET_BRANCH
      t('repos.pull_requests.operate_log.changed_target_branch_html', user_link: build_user_link.call, suffix: operate_log_push_code_help(log.metadata&.dig('reset_states')))
    when AC::PR_PUSH_CODE
      t('repos.pull_requests.operate_log.pushed_html', user_link: build_user_link.call, suffix: operate_log_push_code_help(log.metadata&.dig('reset_states')))
    when AC::PR_FORCE_PUSH_CODE
      t('repos.pull_requests.operate_log.force_pushed_html', user_link: build_user_link.call, suffix: operate_log_push_code_help(log.metadata&.dig('reset_states')))
    when AC::PR_RESET_REVIEWER_RESULT
      reset_content(log, viewer, build_user_link.call)
    when AC::PR_DISMISS_REVIEW
      t('repos.pull_requests.operate_log.dismissed_review_html', user_link: build_user_link.call, subject_link: build_subject_link.call)
    when AC::PR_ADD_LABEL
      t('repos.pull_requests.operate_log.added_label_html', user_link: build_user_link.call, label: label_ref(log))
    when AC::PR_REMOVE_LABEL
      t('repos.pull_requests.operate_log.removed_label_html', user_link: build_user_link.call, label: label_ref(log))
    when AC::PR_LINK_TICKET
      t('repos.pull_requests.operate_log.linked_ticket_html', user_link: build_user_link.call, ticket: ticket_content(log))
    when AC::PR_UNLINK_TICKET
      t('repos.pull_requests.operate_log.unlinked_ticket_html', user_link: build_user_link.call, ticket: ticket_content(log))
    else
      ''
    end
  end

  # PR_LINK_TICKET/PR_UNLINK_TICKET logs never set change_type (see
  # TicketLink#two_way_link_to_ticket), so the polymorphic after_change
  # association can't resolve — look the ticket up by after_change_id
  # directly instead.
  def ticket_content(log)
    ticket = Ticket.find_by(id: log.after_change_id)
    if ticket.present? && ticket.team.present?
      link_to_url "#{ticket.team.name} Ticket #{ticket.ident}", team_ticket_show_path(ticket.team.path, ticket.id)
    else
      t('repos.pull_requests.operate_log.deleted_ticket', ident: log.after_change_value)
    end
  end

  # PR_ADD_BLOCK_PR/PR_REMOVE_BLOCK_PR logs store the referenced PR's iid and
  # title in metadata (see PrBlock#add_block_pr_log) — there's no display_*
  # accessor on OperateLog to fall back on.
  def block_pr_ref(log)
    "!#{log.metadata&.dig('ref_pr_iid')} #{log.metadata&.dig('ref_pr_title')}"
  end

  # PR_ADD_LABEL/PR_REMOVE_LABEL logs never set change_type (see
  # LabelPullRequestRef#create_operate_log), so log.after_change can't
  # resolve through the polymorphic association — look the label up directly.
  def label_ref(log)
    label = Label.find_by(id: log.after_change_id)
    tag.span(label&.name || log.after_change_value, class: 'ui label',
             style: "background-color: transparent; color: ##{label&.color}")
  end

  # "Cancel Review" (first person) when the current viewer is the one who
  # reset their own result; "Reset X to Not reviewed" (third person) otherwise.
  def reset_content(log, viewer, user_link)
    if log.user_id == viewer&.id
      tag.b(t('repos.pull_requests.operate_log.cancel_review'), class: 'reset_test_pass')
    else
      t('repos.pull_requests.operate_log.reset_reviewer_html', user_link:)
    end
  end

  def log_codeowner
    tag.span(t('repos.pull_requests.operate_log.codeowner'), class: 'log-codeowner')
  end

  # User#nickname/#display_name are not usable here (display_name is
  # undefined on User); use the same name-fallback UserSerializer relies on.
  # Styled like other in-line links in the PR views (_merge_box.html.erb).
  def user_link_for(user, fallback_name, team)
    if user.present?
      link_to_url(user.name.presence || user.username, user_profile_path(user),
                  target: '_blank', class: 'font-medium text-(--color-primary) hover:underline')
    else
      t('repos.pull_requests.operate_log.deleted_user', name: fallback_name || '')
    end
  end

  def operate_log_push_code_help(reset_states)
    return '' if reset_states.blank?

    names = Array(reset_states).map { |state| t("repos.pull_requests.operate_log.reset_state.#{state}", default: state) }
    t('repos.pull_requests.operate_log.reset_suffix', states: names.join(', '))
  end

  MERGE_METHOD_KEYS = {
    'merge'                 => :merge,
    'squash'                => :squash,
    'rebase'                => :rebase,
    PullRequest::AUTO_MERGE => :auto_merge
  }.freeze

  def merge_method_label(merge_method)
    key = MERGE_METHOD_KEYS[merge_method]
    key ? t("repos.pull_requests.operate_log.merge_method.#{key}") : merge_method
  end

  def get_role_msg(score, state_type = nil)
    role = case score.to_i.abs
           when 3
             log_codeowner
           when 2
             tag.span(t('repos.pull_requests.operate_log.primary_reviewer'), class: 'log-reviewer')
           else
             tag.span(t('repos.pull_requests.operate_log.general_reviewer'), class: 'log-reviewer')
           end
    operator = '+'
    operator = '-' if state_type == OperateLog::CHECK_OVER && !score.to_i.zero?
    [ role, operator ]
  end
end
