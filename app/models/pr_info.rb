# encoding: utf-8

# == Schema Information
#
# Table name: pr_infos(Pull request metadata)
#
#  id                 :integer          not null, primary key
#  additions          :integer
#  base_commit_sha    :string
#  body               :text
#  commits_count      :integer
#  deletions          :integer
#  head_commit_sha    :string
#  merge_intent       :jsonb
#  merged_base_sha    :string
#  merged_commit_shas :jsonb            not null
#  real_size          :string
#  st_commits         :text
#  st_diffs           :text
#  start_commit_sha   :string
#  state              :string
#  viewed_diff_files  :text
#  created_at         :datetime
#  updated_at         :datetime
#  pull_request_id    :integer
#
# Indexes
#
#  idx_pr_infos_head_commit_sha  (head_commit_sha)
#  idx_pr_infos_pending_merge    (pull_request_id) WHERE (merge_intent IS NOT NULL)
#  uq_pr_infos_pr                (pull_request_id) UNIQUE
#

#
class PrInfo < ActiveRecord::Base
  serialize :st_commits, coder: YAML
  serialize :st_diffs, coder: YAML
  serialize :viewed_diff_files, coder: JSON, type: Hash

  VIEWED_FILE_IDENTITY = :new_path
  PER_PAGE_COMMIT_COUNT = 50

  # What set_diffs recorded (nil until the diffs were loaded): the diffs
  # themselves, or that there were too many of them to collect
  COLLECTED = 'collected'
  OVERFLOW  = 'overflow'
  STATES    = [ COLLECTED, OVERFLOW ].freeze

  belongs_to :pull_request, touch: true, inverse_of: :pr_info

  before_update :refresh_viewed_diff_files

  after_initialize do
    self.viewed_diff_files = {} if viewed_diff_files.nil?
    self.viewed_diff_files.default = []
  end

  def diff_refs
    Diff::DiffRefs.new(
      base_sha:  base_commit_sha,
      start_sha: start_commit_sha,
      head_sha:  head_commit_sha
    )
  end

  def diff_stats
    @diff_stats ||= pull_request.repo.repository.diff_stats(base_commit_sha, head_commit_sha)
  end

  def diff_refs_valid?
    base_commit_sha && start_commit_sha && head_commit_sha
  end

  def save_git_content
    set_git_content
    save if changed?
  end

  def st_diffs
    if updated_at && updated_at < Time.zone.local(2015, 8, 11, 20)
      [ GitObject::Diff::BROKEN_DIFF ]
    else
      super
    end
  end

  def additions
    retrieve_changed_line
    super
  end

  def deletions
    retrieve_changed_line
    super
  end

  def diffs_overflow?
    if state.nil?
      (st_diffs || []).size >= Commit.max_diff_options[:max_files]
    else
      state == OVERFLOW
    end
  end

  # return [String]
  def diffs_real_size
    real_size ||
      (broken_diffs? && '?') ||
      st_diffs.size.to_s
  end

  # Old GitLab implementations may have generated diffs as ["--broken-diff"].
  def broken_diffs?
    st_diffs.nil? || st_diffs == [ GitObject::Diff::BROKEN_DIFF ]
  end

  def viewed_file?(user, path)
    viewed_diff_files[path].include?(user.try(:id))
  end

  def update_viewed_file(user, path, viewed: true)
    return false unless user
    return false unless st_diffs.respond_to?(:none?)
    return false if st_diffs.none? { |diff| diff[VIEWED_FILE_IDENTITY] == path }
    return true if viewed_diff_files[path].include?(user.id) == viewed

    viewed_diff_files[path] = if viewed
                                viewed_diff_files[path] + [ user.id ]
                              else
                                viewed_diff_files[path] - [ user.id ]
                              end

    save
  end

  def all_commits
    if commits_count <= PER_PAGE_COMMIT_COUNT
      st_commits
    else
      (raw_compare.commits || []).map(&:to_hash)
    end
  end

  private

  def set_git_content
    raw_compare(reload: true)

    set_commit_shas

    if base_commit_sha_changed? || head_commit_sha_changed?
      set_commits
      set_diffs
      set_changed_line
    end
  end

  def set_commit_shas
    self.base_commit_sha  = raw_compare.base_sha
    self.start_commit_sha = raw_compare.start_sha
    self.head_commit_sha  = raw_compare.head_sha
  end

  def set_commits
    self.st_commits = (raw_compare.commits({ limit: PER_PAGE_COMMIT_COUNT }) || []).map(&:to_hash)
    self.commits_count = pull_request.gitaly_commit_count
  end

  def set_diffs
    diff_collection = raw_compare.diffs(Commit.max_diff_options)

    self.st_diffs = diff_collection.map(&:to_hash)
    self.real_size = diff_collection.real_size

    self.state = diff_collection.overflow? ? OVERFLOW : COLLECTED
  end

  def set_changed_line
    self.additions = diff_stats.reduce(0) { |sum, stat| sum + stat.additions }
    self.deletions = diff_stats.reduce(0) { |sum, stat| sum + stat.deletions }
  end

  def retrieve_changed_line
    set_changed_line && save if read_attribute(:additions).nil? && read_attribute(:deletions).nil? && diff_refs.complete?
  end

  def refresh_viewed_diff_files
    paths = []
    self.st_diffs.each do |diff|
      path = diff[VIEWED_FILE_IDENTITY]
      paths << path

      old_diff = self.st_diffs_was.find { |old_diff| old_diff[VIEWED_FILE_IDENTITY] == path }
      next unless old_diff
      self.viewed_diff_files.delete(path) if old_diff[:diff] != diff[:diff]
    end
    self.viewed_diff_files.slice!(*paths)
  rescue
  end

  def raw_compare(reload: false)
    @raw_compare = nil if reload
    @raw_compare ||= pull_request.raw_compare
  end
end
