# == Schema Information
#
# Table name: pr_blocks
#
#  id                  :integer          not null, primary key
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  pull_request_id     :integer
#  ref_pull_request_id :integer
#
# Indexes
#
#  index_pr_blocks_on_pull_request_id      (pull_request_id)
#  index_pr_blocks_on_ref_pull_request_id  (ref_pull_request_id)
#

class PrBlock < ActiveRecord::Base
  MAX_REF_COUNT = 99
  default_scope { order(id: :desc) }

  belongs_to :pull_request
  belongs_to :ref_pull_request, foreign_key: 'ref_pull_request_id', class_name: 'PullRequest'

  validate :cannot_depend_on_self
  validate :dependent_on_other_prs
  validate :check_pr_status
  validate :check_pr_deleted
  validates :pull_request, uniqueness: { scope: :ref_pull_request }

  after_create :add_block_pr_log
  after_destroy :remove_block_pr_log
  after_commit :clear_ref_pull_requests_cache

  delegate :iid, :display_title, to: :ref_pull_request, prefix: :ref_pr

  def add_block_pr_log
    ref_pr = ref_pull_request
    OperateLogs::Writers.record(
      pull_request,
      user: pull_request.updated_by,
      action: OperateLogs::ActionCode::PR_ADD_BLOCK_PR,
      after_change_id: ref_pr.id, after_change_value: ref_pr.iid.to_s,
      ref_pr_iid: ref_pr.iid, ref_pr_title: ref_pr.title
    )
  end

  def remove_block_pr_log
    ref_pr = ref_pull_request
    OperateLogs::Writers.record(
      pull_request,
      user: pull_request.updated_by,
      action: OperateLogs::ActionCode::PR_REMOVE_BLOCK_PR,
      after_change_id: ref_pr.id, after_change_value: ref_pr.iid.to_s,
      ref_pr_iid: ref_pr.iid, ref_pr_title: ref_pr.title
    )
  end

  private

  def cannot_depend_on_self
    pull_request.errors.add(:base, 'Cannot depend on itself') if ref_pull_request == pull_request
  end

  def check_pr_status
    error_message = nil
    if ref_pull_request.pr_blocks.exists?
      error_message = 'ref_pr_blocked'
    elsif ref_pull_request.merged?
      error_message = 'ref_pr_merged'
    elsif ref_pull_request.closed?
      error_message = 'ref_pr_closed'
    end

    pr_update_messages = {
      'ref_pr_merged' => 'The Pull Request you added as a dependency [!%{iid} %{title}] has been merged. Please refresh and try again.',
      'ref_pr_closed' => 'The Pull Request you added as a dependency [!%{iid} %{title}] has been closed. Please refresh and try again.'
    }
    pull_request.errors.add(:base, (pr_update_messages[error_message] || error_message) % { iid: ref_pr_iid, title: ref_pr_display_title }) if error_message.present?
  end

  def check_pr_deleted
    pull_request.errors.add(:base, 'The Pull Request you added as a dependency has been deleted. Please refresh and try again') if ref_pull_request.blank?
  end

  def dependent_on_other_prs
    depended_on_prs = PrBlock.where(ref_pull_request: pull_request)
    if depended_on_prs.exists?
      pull_request.errors.add(:base, ('[!%{ref_iid} %{ref_title}] already has %{depended_on_prs_count} Pull Request(s) as dependencies, cyclic addition is not allowed.' % {
                                depended_on_prs_count: depended_on_prs.count,
                                ref_iid: ref_pr_iid, ref_title: ref_pr_display_title
                              }))
    end
  end

  def ref_pull_request_url
    if ref_pull_request.present?
      "<a href='/#{ref_pull_request.repo.path_with_namespace}/pulls/#{ref_pr_iid}'>!#{ref_pr_iid} #{ref_pr_display_title}</a>"
    end
  end

  def clear_ref_pull_requests_cache
    pull_request.ref_pr_exists = pull_request.ref_pull_requests.exists?
    pull_request.save
    Rails.cache.delete(CacheKey.pr_ref_ids(pull_request.id))
  end
end
