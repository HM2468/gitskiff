# == Schema Information
#
# Table name: repo_push_configs
#
#  id                              :integer          not null, primary key
#  author_email_suffix             :string           default("")
#  commit_message_regex            :string(1024)     default("")
#  except_manager                  :boolean          default(FALSE)
#  max_file_size                   :integer          default(0)
#  require_author_email_registered :boolean          default(FALSE)
#  restrict_author_email_suffix    :boolean          default(FALSE)
#  restrict_branch                 :boolean          default(FALSE)
#  restrict_commit_message         :boolean          default(FALSE)
#  restrict_file_size              :boolean          default(FALSE)
#  restrict_push_own_commit        :boolean          default(FALSE)
#  restrict_submission_username    :boolean          default(FALSE)
#  created_at                      :datetime
#  updated_at                      :datetime
#  repo_id                         :integer
#
# Indexes
#
#  idx_repo_push_cfg_repo  (repo_id)
#

class RepoPushConfig < ActiveRecord::Base
  belongs_to :repo

  validate :validate_file_size
  validate :not_fork_repo
  # An enabled rule without its value is meaningless
  validates :commit_message_regex, presence: true, if: :restrict_commit_message
  validates :author_email_suffix, presence: true, if: :restrict_author_email_suffix
  validates :max_file_size, numericality: { greater_than: 0 }, if: :restrict_file_size

  # @param [Repo] current_repo
  # @param [User] user
  def skip_manager?(current_repo, user)
    return false if current_repo.nil? || user.nil?
    !current_repo.fork? && self.except_manager && user.can_admin_repo?(current_repo)
  end

  # @param [Repo] current_repo
  # @param [User] user
  def push_checks_enabled?(current_repo, user)
    return false unless allow_invoke?(current_repo, user)
    [
      restrict_commit_message,
      restrict_author_email_suffix,
      restrict_push_own_commit
    ].include? true
  end

  def allow_invoke?(current_repo, user)
    return false unless Setting.access_push_rules?(current_repo.id)
    return false if current_repo.nil? || user.nil? || skip_manager?(current_repo, user)
    true
  end

  # @return [String]
  def author_email_suffixes
    author_email_suffix.to_s.split(';')
  end

  # @param email [String]
  # @return Boolean
  def check_email_suffix(email)
    return true unless restrict_author_email_suffix

    author_email_suffixes.any? { |suffix| email.end_with?(suffix) }
  end

  # @param message [String]
  # @return Boolean
  def check_commit_message(message)
    return true unless restrict_commit_message

    Regexp.new(commit_message_regex).match?(message)
  end

  # @param memsize [Integer]
  # @return Boolean
  def check_file_size(memsize)
    return true unless restrict_file_size

    memsize <= max_file_size * 1024 * 1024
  end

  private

  def validate_file_size
    return if max_file_size.nil?
    if max_file_size < 0 || max_file_size > repo_file_size_limit
      errors.add(:max_file_size, :range_error, min: 1, max: repo_file_size_limit)
    end
  end

  def not_fork_repo
    errors.add(:repo_id, :not_be_fork_repo) if repo.present? && repo.fork?
  end

  def repo_file_size_limit
    self.repo.single_file_limit
  end
end
