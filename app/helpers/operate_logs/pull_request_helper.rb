module OperateLogs::PullRequestHelper
  def pr_operate_log_icon_helper(log, is_ent_call = false)
    case log.state_type
    when OperateLog::SET_ASSIGNEE, OperateLog::SET_TESTER, OperateLog::SET_API_REVIEWER, OperateLog::SET_CODEOWNER, OperateLog::SET_CODEOWNER_WITH_ASSIGN
        'add user icon'
    when OperateLog::UNSET_ASSIGNEE, OperateLog::UNSET_TESTER, OperateLog::UNSET_CODEOWNER
        'remove user icon'
    when OperateLog::SET_MILESTONE, OperateLog::UNSET_MILESTONE
        'flag icon'
    when OperateLog::MERGED_PR, OperateLog::REOPENED_PR
        'fa-code-fork icon'
    when OperateLog::ADD_BLOCK_PR, OperateLog::REMOVE_BLOCK_PR
        'fa-code-fork icon'
    when OperateLog::CLOSED_PR
        'remove icon'
    when OperateLog::CHECK_PASS, OperateLog::FORCE_CHECK_PASS, OperateLog::API_REVIEW_PASS, OperateLog::FORCE_API_REVIEW_PASS, OperateLog::CHECK_OVER
        'fa-calendar-check-o icon'
    when OperateLog::TEST_PASS, OperateLog::FORCE_TEST_PASS
        'fa-check-circle icon'
    when OperateLog::PUSH_CODE, OperateLog::FORCE_PUSH_CODE
        'arrow circle up icon'
    when OperateLog::LABEL, OperateLog::UNLABEL, TicketOperateLog::STATE_TYPE[:add_label], TicketOperateLog::STATE_TYPE[:remove_label]
        'tag icon'
    when OperateLog::CHANGE_DRAFT, OperateLog::CANCEL_DRAFT
        is_ent_call ? 'gitskiff-icon ic_draft' : 'icon iconfont icon-ic_draft'
    when OperateLog::LINK_TICKET
        'linkify icon'
    when OperateLog::UNLINK_TICKET
        'unlinkify icon'
    when OperateLog::REVIEW_RECHECK
        'iconfont icon-ic_review icon'
    else
        'write icon'
    end
  end

  def pr_operate_log_helper(log, team: nil, user: nil, from_team: nil)
    c_user = user || current_user
    if log.operated_by.is_a?(User)
      user = log.operated_by
      name = user&.nickname(c_user, team).presence || log.display_comment
    end

    build_user_link = -> do
      user.present? ? link_to_url(name, ::Gitskiff::Routes.url_helpers.user_path(user)) : ('%{log_display_comment} (deleted)' % { log_display_comment: log.display_comment })
    end

    case log.state_type
    when OperateLog::SET_ASSIGNEE
      score = log.after_change_value
      if score.to_i.zero?
        user_link = build_user_link.call
        ('Assigned %{user_link} to participate in review' % { user_link: })
      else
        role, _ = get_role_msg(score)
        ('Assigned %{role}%{user_link} to participate in review' % { role:, user_link: })
      end
    when OperateLog::UNSET_ASSIGNEE
      score = log.after_change_value
      user_link = build_user_link.call
      if score.to_i.zero?
        ('Unassigned %{user_link} from review' % { user_link: })
      else
        role, _ = get_role_msg(score)
        ('Unassigned %{role}%{user_link} from review' % { role:, user_link: })
      end
    when OperateLog::SET_TESTER
      user_link = build_user_link.call
      ('Assigned tester %{user_link}' % { user_link: })
    when OperateLog::UNSET_TESTER
      user_link = build_user_link.call
      ('Unassigned tester %{user_link}' % { user_link: })
    when OperateLog::SET_API_REVIEWER
      user_link = build_user_link.call
      ('Assigned API reviewer %{user_link}' % { user_link: })
    when OperateLog::UNSET_API_REVIEWER
      user_link = build_user_link.call
      ('Unassigned API reviewer %{user_link}' % { user_link: })
    when OperateLog::SET_CODEOWNER_WITH_ASSIGN
      user_link = build_user_link.call
      ('Assigned %{user_link} for review' % { user_link: })
    when OperateLog::SET_CODEOWNER
      user_link = build_user_link.call
      ('%{user_link} was set as %{codeowner}' % { user_link:, codeowner: log_codeowner })
    when OperateLog::UNSET_CODEOWNER
      user_link = build_user_link.call
      ('%{user_link} was unset as %{codeowner}' % { user_link:, codeowner: log_codeowner })
    when OperateLog::SET_MILESTONE
      milestone = log.operated_by
      operated_content = milestone_content(milestone, log.display_comment)
      if log.before_change_id.to_i == 0
        new_operate_log_t('setting', { attr: new_operate_log_t('milestone'), change: operated_content })
      else
        before_milestone = log.before_change
        before_value = milestone_content(before_milestone, log.display_before_change_value)
        new_operate_log_t('change', { through: nil, attr: new_operate_log_t('milestone'), before_change: before_value, after_change: operated_content })
      end
    when OperateLog::UNSET_MILESTONE
      if log.before_change_id.present?
        milestone = log.before_change
        content = milestone_content(milestone, log.display_before_change_value)
      end
      new_operate_log_t('change', { through: nil, attr: new_operate_log_t('milestone'), before_change: content, after_change: new_operate_log_t('not_set') })
    when OperateLog::MERGED_PR
      'Merged Pull Request' + merged_pr_reasion(log.display_comment)
    when OperateLog::CLOSED_PR
      'Closed Pull Request'
    when OperateLog::REOPENED_PR
      'Reopened Pull Request' + operate_log_push_code_help(log.comment)
    when OperateLog::CHECK_PASS
      score = log.after_change_value
      if score.to_i.zero?
        pass_content('Complete Review')
      else
        role, operator = get_role_msg(score)
        score = score.to_i.abs
        ('%{role} review passed, Pull Request score: %{operator}%{score}' % { role:, operator:, score: })
      end
    when OperateLog::FORCE_CHECK_PASS
      pass_content('All approved')
    when OperateLog::CHECK_OVER
      score = log.after_change_value
      if score.nil?
        pass_content('Review completed')
      else
        role, operator = get_role_msg(score, OperateLog::CHECK_OVER)
        score = score.to_i.abs
        ('%{role} review completed, Pull Request score: %{operator}%{score}' % { role:, operator:, score: })
      end
    when OperateLog::TEST_PASS
      pass_content('Complete Testing')
    when OperateLog::FORCE_TEST_PASS
      pass_content('Complete Testing (all)')
    when OperateLog::API_REVIEW_PASS
      pass_content('API approval')
    when OperateLog::FORCE_API_REVIEW_PASS
      pass_content('All approved via API')
    when OperateLog::CHANGE_DRAFT
      pass_content('Set as draft')
    when OperateLog::CANCEL_DRAFT
      pass_content('Cancel draft setting')
    when OperateLog::ADD_BLOCK_PR
      ('Dependency PR %{log_display_after_change_value} has been added' % { log_display_after_change_value: log.display_after_change_value })
    when OperateLog::REMOVE_BLOCK_PR
      ('Dependency PR %{log_display_after_change_value} has been removed' % { log_display_after_change_value: log.display_after_change_value })
    when OperateLog::UPDATE
      'Updated Pull Request'
    when OperateLog::UPDATE_TITLE
      'Updated title'
    when OperateLog::UPDATE_BODY
      'Updated description'
    when OperateLog::CHANGE_TARGET_BRANCH
      "Changed target branch #{operate_log_push_code_help(log.comment)}"
    when OperateLog::PUSH_CODE
      "<b class= 'push_log'>Pushed code #{operate_log_push_code_help(log.display_comment)}"
    when OperateLog::FORCE_PUSH_CODE
      "Force pushed code #{operate_log_push_code_help(log.comment)}"
    when OperateLog::RESET_ASSIGN_RESULT
      user_link = build_user_link.call
      reset_content('check', log, user, user_link)
    when OperateLog::RESET_TEST_RESULT
      user_link = build_user_link.call
      reset_content('test', log, user, user_link)
    when OperateLog::RESET_API_REVIEW_RESULT
      user_link = build_user_link.call
      reset_content('apireview', log, user, user_link)
    when OperateLog::LABEL, TicketOperateLog::STATE_TYPE[:add_label]
      "#{new_operate_log_t(:add_label, change_text: labels_html(log.after_change))}"
    when OperateLog::UNLABEL, TicketOperateLog::STATE_TYPE[:remove_label]
      "#{new_operate_log_t(:remove_label, change_text: labels_html(log.after_change))}"
    when TicketOperateLog::STATE_TYPE[:setting_priority]
      options = {
        attr: 'Priority',
        change: priority_text(log.after_change_value.to_i, from_team:),
        through: ''
      }
      ('%{through} sets %{attr} to %{change}' % options)
    when TicketOperateLog::STATE_TYPE[:change_priority]
      options = {
        attr: 'Priority',
        before_change: priority_text(log.before_change_value.to_i, from_team:),
        after_change: priority_text(log.after_change_value.to_i, from_team:),
        through: ''
      }
      ('%{through} change <b>%{attr}</b> from <b>%{before_change}</b> to <b>%{after_change}</b>' % options)
    when OperateLog::LINK_TICKET
      "#{operate_log_t(:related)} #{ticket_content(log)}"
    when OperateLog::UNLINK_TICKET
      "#{operate_log_t(:unrelated)} #{ticket_content(log)}"
    when OperateLog::REVIEW_RECHECK
      user_link = build_user_link.call
      "Request #{user_link} <a href='#note_#{log.display_comment}'>Re-evaluate</a>"
    else
      ''
    end
  end

  def ticket_content(log)
    if log.after_change.present?
      ticket = log.after_change
      link_to_url "#{ticket.repo&.path_with_namespace} Ticket #{ticket.ident}", ticket_path(ticket)
    else
      "Ticket #{log.display_after_change_value} (Deleted)"
    end
  end

  def milestone_content(milestone, content)
    milestone.present? ? link_to_url(milestone.display_title, milestone_path(milestone)) : "#{content}(Deleted)"
  end

  def pass_content(content)
    "<b class='check_test_pass'>#{content}</b>"
  end

  PR_OPERATE_RESET_NAMES = {
    'check'      => 'Cancel Review',
    'test'       => 'Cancel Test',
    'apireview'  => 'Cancel API review'
  }.freeze

  PR_OPERATE_UN_NAMES = {
    'check'      => 'Not reviewed',
    'test'       => 'Not tested',
    'apireview'  => 'API not yet approved'
  }.freeze

  def reset_content(type, log, user, user_link)
    if log.user_id == user&.id
      "<b class='reset_test_pass'>#{PR_OPERATE_RESET_NAMES[type] || "Cancel #{type}"}</b>"
    else
      "Reset #{user_link} to #{PR_OPERATE_UN_NAMES[type] || type}."
    end
  end

  def log_maintainer(content)
    "<span class='log-reviewer'>#{content}</span>"
  end

  def log_reviewer(content)
    "<span class='log-reviewer'>#{content}</span>"
  end

  def log_codeowner(content = 'CODEOWNER')
    "<span class='log-codeowner'>#{content}</span>"
  end

  def operate_log_push_code_help(type)
    return '' unless type.present?
    state_changes = type.split('_')
    return '' if state_changes.empty?
    pr_state_names = { 'uncheck' => 'Not reviewed', 'untest' => 'Not tested', 'unapireview' => 'API not yet approved', 'merged' => 'Merged', 'closed' => 'Closed', 'reopened' => 'Reopened' }
    changes_str = state_changes.map { |change_type| pr_state_names[change_type] || change_type }
    ", and reset to#{changes_str.join(',')}"
  end

  def merged_pr_reasion(comment)
    detail = case comment
             when PullRequest::API_MERGE
               'Merge via API'
             when PullRequest::WEB_MERGE
               'Merge via Web'
             when PullRequest::COMMIT_MERGE
               'Auto Merge'
             else
               ''
             end
    detail = "(#{detail})" if detail.present?
    detail
  rescue
    ''
  end

  def get_role_msg(score, state_type = nil)
    role = case score.to_i.abs
           when 3
             log_codeowner('CODEOWNER')
           when 2
             log_maintainer('Primary Reviewer')
           else
             log_reviewer('General reviewer')
           end
    operator = '+'
    operator = '-' if state_type == OperateLog::CHECK_OVER && !score.to_i.zero?
    [ role, operator ]
  end
end
