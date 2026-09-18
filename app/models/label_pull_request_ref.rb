# == Schema Information
#
# Table name: label_pull_request_refs(Pull request - label mappings)
#
#  id              :integer          not null, primary key
#  created_at      :datetime
#  updated_at      :datetime
#  label_id        :integer          not null
#  pull_request_id :integer          not null
#
# Indexes
#
#  idx_label_pr_label_id    (label_id)
#  uq_label_pr_pr_label_id  (pull_request_id,label_id) UNIQUE
#

class LabelPullRequestRef < ActiveRecord::Base
  attr_accessor :updated_by

  validates :label, presence: true
  validates :pull_request, presence: true

  belongs_to :label, touch: true
  belongs_to :pull_request, touch: true

  after_create -> { create_operate_log(:add) }
  after_destroy -> { create_operate_log(:remove) }
  def create_operate_log(type)
    actor  = updated_by.presence || pull_request.updated_by
    action = type == :add ? OperateLogs::ActionCode::PR_ADD_LABEL : OperateLogs::ActionCode::PR_REMOVE_LABEL
    OperateLogs::Writers.record(
      pull_request,
      user: actor, action:,
      after_change_id: label.id, after_change_value: label.name
    )
  end
end
