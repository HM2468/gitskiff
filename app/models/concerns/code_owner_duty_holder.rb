module CodeOwnerDutyHolder
  extend ActiveSupport::Concern

  included do
    has_one :code_owner_duty, class_name: 'CodeOwnerDuty', dependent: :destroy, foreign_key: 'pr_reviewer_id', inverse_of: :pr_reviewer
  end

  def add_code_owner(code_owner, new_reviewer: false)
    attrs = {
      rule_regex: code_owner[:rule_regex],
      line_num: code_owner[:line_num],
      file_path: code_owner[:file_path],
      commit_id: code_owner[:commit_id]
    }
    if code_owner_duty.present?
      if code_owner_duty.file_path != code_owner[:file_path] || code_owner_duty.line_num != code_owner[:line_num]
        code_owner_duty.update(attrs)
      end
    else
      create_code_owner_duty(attrs)
      pr = self.pull_request
      if new_reviewer
        pusher = pr&.repo&.repository&.commit(code_owner[:commit_id])&.author
        OperateLogs::Writers.record(
          pr,
          user: pusher,
          action: OperateLogs::ActionCode::PR_SET_CODEOWNER_WITH_ASSIGN,
          after_change_id: user.id, reviewer_name: user.name
        )
      else
        OperateLogs::Writers.record(
          pr,
          user: pr.updated_by,
          action: OperateLogs::ActionCode::PR_SET_CODEOWNER,
          after_change_id: user.id, reviewer_name: user.name
        )
      end
    end
  end

  def code_owner?
    self.code_owner_duty.present?
  end
end
