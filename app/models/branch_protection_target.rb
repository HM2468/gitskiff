# frozen_string_literal: true

# == Schema Information
#
# Table name: branch_protection_targets
#
#  id                 :bigint(8)        not null, primary key
#  normalized_pattern :string           not null
#  pattern            :string           not null
#  target_type        :string           not null
#  created_at         :datetime         not null
#  updated_at         :datetime         not null
#  policy_id          :bigint(8)        not null
#  repo_id            :bigint(8)        not null
#
# Indexes
#
#  idx_bpt_policy                              (policy_id)
#  idx_bpt_repo_type                           (repo_id,target_type)
#  idx_bpt_unique_repo_type_pattern            (repo_id,target_type,normalized_pattern) UNIQUE
#  index_branch_protection_targets_on_repo_id  (repo_id)
#
# Foreign Keys
#
#  fk_rails_...  (policy_id => branch_protection_policies.id)
#  fk_rails_...  (repo_id => repos.id)
#

class BranchProtectionTarget < ActiveRecord::Base
  belongs_to :repo
  belongs_to :policy, class_name: 'BranchProtectionPolicy', foreign_key: :policy_id

  enum :target_type, {
    exact:   'exact',
    prefix:  'prefix',
    glob:    'glob',
    default: 'default'
  }

  validates :pattern, presence: true, length: { maximum: 255 }
  validates :target_type, presence: true
  validate  :pattern_format
  validate  :policy_repo_must_match

  before_validation :set_repo_from_policy
  before_validation :set_normalized_pattern
  after_commit      :trigger_policy_sync

  def matches?(branch_name)
    return false if branch_name.blank?
    case target_type
    when 'exact'   then normalized_pattern == branch_name
    when 'prefix'  then branch_name.start_with?(normalized_pattern)
    when 'glob'    then File.fnmatch(pattern, branch_name)
    when 'default' then true
    else false
    end
  end

  def sort_key
    case target_type
    when 'exact'   then [ 0, 0, id.to_i ]
    when 'prefix'  then [ 1, -normalized_pattern.length, id.to_i ]
    when 'glob'    then [ 2, -glob_specificity, id.to_i ]
    when 'default' then [ 3, 0, id.to_i ]
    else [ 4, 0, id.to_i ]
    end
  end

  private

  def trigger_policy_sync
    policy.sync_branch_protection_states
    policy.sync_git_review_config
  rescue => e
    Gitskiff::AppLogger.error("BranchProtectionTarget#trigger_policy_sync error: #{e.message}")
  end

  def set_repo_from_policy
    self.repo_id ||= policy&.repo_id
  end

  def set_normalized_pattern
    self.normalized_pattern = case target_type
                              when 'exact'   then pattern.to_s.strip
                              when 'prefix'  then pattern.to_s.strip
                              when 'glob'    then pattern.to_s.strip
                              when 'default' then '*'
                              else pattern.to_s.strip
                              end
  end

  def pattern_format
    return if pattern.blank?

    case target_type
    when 'exact'
      errors.add(:pattern, 'cannot contain wildcards for exact type') if pattern.include?('*') || pattern.include?('?')
    when 'prefix'
      errors.add(:pattern, 'cannot be empty') if pattern.blank?
    end
  end

  def glob_specificity
    normalized_pattern.to_s.delete('*?[]{}').length
  end

  def policy_repo_must_match
    return if policy.blank? || repo_id.blank? || policy.repo_id == repo_id
    errors.add(:repo_id, 'must match policy repo')
  end
end
