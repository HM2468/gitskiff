# frozen_string_literal: true

# == Schema Information
#
# Table name: comments
#
#  id               :integer          not null, primary key
#  author_id        :integer
#  updated_by_id    :integer
#  target_type      :string
#  target_id        :bigint
#  body             :text
#  repo_id          :integer          default(0)
#  parent_id        :bigint
#  root_id          :bigint
#  level            :integer          default(0)
#  pr_review_id     :bigint
#  diff_position_id :integer
#  commit_id        :string
#  created_at       :datetime
#  updated_at       :datetime
#

class Comment < ActiveRecord::Base
  enum :target_type, {
    ticket:       'Ticket',
    pull_request: 'PullRequest',
    commit:       'Commit'
  }, prefix: :for

  belongs_to :repo, class_name: 'Repo', foreign_key: 'repo_id', optional: true
  belongs_to :target, polymorphic: true, optional: true
  belongs_to :author, class_name: 'User', optional: true
  belongs_to :updated_by, class_name: 'User', optional: true
  belongs_to :parent, class_name: 'Comment', optional: true
  belongs_to :pr_review, optional: true

  has_many :children, class_name: 'Comment', foreign_key: :parent_id, dependent: :destroy

  def root?
    parent_id.nil?
  end

  def root_comment_id
    root_id || id
  end

  def for_pr_review?
    pr_review_id.present?
  end
end
