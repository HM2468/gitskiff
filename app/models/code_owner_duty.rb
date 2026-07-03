# == Schema Information
#
# Table name: code_owner_duties(Code owner duty assignments)
#
#  id         :integer          not null, primary key
#  file_path  :string(191)
#  line_num   :string(191)
#  rule_regex :string(191)
#  assign_id  :integer
#  commit_id  :string(191)
#
# Indexes
#
#  index_code_owner_duties_on_assign_id  (assign_id)
#

class CodeOwnerDuty < ActiveRecord::Base
  belongs_to :assign, foreign_key: :assign_id, class_name: 'PrReviewer'

  delegate :user, :accepted?, to: :assign

  delegate :repo, to: :assign

  validates :rule_regex, :line_num, :file_path, :commit_id, presence: true

  after_destroy :add_code_owner_revoke_log, :expire_code_owner_user_ids_cache
  after_create :expire_code_owner_user_ids_cache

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
    assign&.pull_request&.repo&.repository&.commit(self.commit_id)&.author
  end

  private

  def add_code_owner_revoke_log
    pr = self.assign.pull_request
    OperateLogs::Writers.record(
      pr,
      user: pr.updated_by,
      action: OperateLogs::ActionCode::PR_UNSET_CODEOWNER,
      after_change_id: user&.id, reviewer_name: user&.name
    )
  end

  def expire_code_owner_user_ids_cache
    assign&.pull_request&.expire_code_owner_user_ids_cache
  end
end
