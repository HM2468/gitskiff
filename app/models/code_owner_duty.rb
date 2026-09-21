# == Schema Information
#
# Table name: code_owner_duties(Code owner duty assignments)
#
#  id             :integer          not null, primary key
#  file_path      :string
#  line_num       :string
#  rule_regex     :string
#  pr_reviewer_id :integer
#  commit_id      :string
#
# Indexes
#
#  idx_code_duty_pr_reviewer_id  (pr_reviewer_id)
#

class CodeOwnerDuty < ActiveRecord::Base
  belongs_to :pr_reviewer, class_name: 'PrReviewer'

  delegate :user, :accepted?, to: :pr_reviewer

  delegate :repo, to: :pr_reviewer

  validates :rule_regex, :line_num, :file_path, :commit_id, presence: true

  after_destroy :add_code_owner_revoke_log

  def to_hash
    {
      user:,
      rule_regex:,
      accepted: accepted?,
      line_num:,
      file_path:,
      commit_id:
    }
  end

  def pusher
    pr_reviewer&.pull_request&.repo&.repository&.commit(self.commit_id)&.author
  end

  private

  def add_code_owner_revoke_log
    pr = self.pr_reviewer.pull_request
    OperateLogs::Writers.record(
      pr,
      user: pr.updated_by,
      action: OperateLogs::ActionCode::PR_UNSET_CODEOWNER,
      after_change_id: user&.id, reviewer_name: user&.name
    )
  end

end
