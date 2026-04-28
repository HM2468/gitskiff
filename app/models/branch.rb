# == Schema Information
#
# Table name: branches(Branches)
#
#  id               :integer          not null, primary key
#  commit_sha       :string(40)       not null
#  committed_date   :datetime         not null
#  deleted_at       :datetime
#  escape_protect   :boolean          default(FALSE)
#  name             :string(255)      not null
#  remark           :string(255)
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  commit_author_id :integer
#  repo_id          :integer          not null
#  user_id          :integer          default(0), not null
#
# Indexes
#
#  branches_repo_id_name_commit_sha_uindex       (repo_id,name,commit_sha) UNIQUE
#  index_branches_on_repo_id_and_committed_date  (repo_id,committed_date)
#  index_branches_on_repo_id_and_deleted_at      (repo_id,deleted_at)
#  index_branches_on_repo_id_and_escape_protect  (repo_id,escape_protect)
#  index_branches_on_repo_id_and_updated_at      (repo_id,updated_at)
#  index_branches_on_repo_id_and_user_id         (repo_id,user_id)
#

class Branch < ActiveRecord::Base
  include Gitskiff::Routes.url_helpers
  validates :name, :commit_sha, :repo_id, :committed_date, presence: true
  validates_length_of :name, maximum: 250
  validates_length_of :remark, maximum: 255
  validates_uniqueness_of :repo_id, scope: [ :name, :deleted_at ]

  belongs_to :user
  belongs_to :commit_author, class_name: 'User'
  belongs_to :repo

  scope :only_deleted, -> { where('deleted_at IS NOT NULL') }
  scope :without_deleted, -> { where('deleted_at IS NULL') }
  scope :active, -> { where('committed_date >= ?', Gitskiff::Git::Branch::STALE_BRANCH_THRESHOLD.ago) }
  scope :stale, -> { where('committed_date < ?', Gitskiff::Git::Branch::STALE_BRANCH_THRESHOLD.ago) }
  scope :without_deleted_by_name, ->(name) { without_deleted.where(name:) }
  scope :sort_deleted, -> { only_deleted.order(deleted_at: :desc) }
  scope :sort_owner, ->(user_id) { without_deleted.where(user_id:).order(updated_at: :desc) }
  scope :sort_without_deleted, -> { without_deleted.order(committed_date: :desc) }
  scope :sort_active, -> { sort_without_deleted.active }
  scope :sort_stale, -> { without_deleted.stale.order(committed_date: :asc) }

  after_commit :expire_limit_exceeded_cache

  def behind
    diverging_commit_counts[0]
  end

  def ahead
    diverging_commit_counts[1]
  end

  def attribute
    return ProtectedBranch::PB_TYPE_ALL unless protected_branch

    if protected_branch.protected?
      ProtectedBranch::PB_TYPE_PROTECTED
    elsif protected_branch.is_readonly?
      ProtectedBranch::PB_TYPE_READONLY
    else
      ProtectedBranch::PB_TYPE_ALL
    end
  end

  def protected_branch
    @protected_branch ||= repo.protected_branches.find_by(name:)
  end

  def diverging_commit_counts
    @diverging_commit_counts ||= begin
                                   return [ 0, 0 ] unless repo.repository

                                   base_sha = repo.repository.commit(default_branch).id
                                   repo.repository.diverging_commit_counts(base_sha, commit_sha)
                                 end
  end

  def pull_request
    return if deleted_at

    return if name != name.strip_emoji

    return if default_branch != default_branch.strip_emoji

    repo.pull_requests.find_by(source_repo: repo_id, source_branch: name, target_branch: default_branch)
  end

  def default_branch
    repo.default_branch
  end

  def default_branch?
    default_branch == name
  end

  def archive_path
    archive_repo_repository_path(repo, ref: name)
  end

  def commit_path
    repo_commit_path(repo, commit_sha)
  end

  def compare_path
    repo_compare_path(repo, default_branch, name)
  end

  def active?
    committed_date >= Gitskiff::Git::Branch::STALE_BRANCH_THRESHOLD.ago
  end

  def stale?
    !active?
  end

  def raw_branch
    @raw_branch ||= repo.repository&.find_branch(name)
  end

  def commit
    @commit ||= Gitskiff::Git::Commit.find(repo.repository, commit_sha)
  end

  def self.clean_invalid_branches(repo)
    branches = repo.repository.branches
    branch_names = branches.map(&:name)
    delete_branches = repo.branches.without_deleted.where('name not in (?) ', branch_names)
    delete_branches.update_all(deleted_at: Time.now)
    branches
  end

  # @param repo [Repo]
  # @param user_id [Integer]
  # @param name [String]
  # @param commit [String|Gitskiff::Git::Commit|Commit]
  # @param time [Time]
  # @return [Branch]
  def self.add_or_recovery_by!(repo, user_id, name, commit, remark: nil, created_at: Time.now)
    commit_sha = (commit.is_a?(Gitskiff::Git::Commit) || commit.is_a?(Commit)) ? commit.id : commit
    branch = repo.branches.without_deleted.find_by(name:)
    branch = repo.branches.find_or_initialize_by(name:, commit_sha:) unless branch
    branch.remark = remark
    branch.deleted_at = nil
    branch.user_id = user_id
    branch.created_at = created_at
    branch.set_commit_info(commit)
    branch.save!
    branch
  end

  def set_commit_info(commit = nil)
    commit = if commit.is_a?(Gitskiff::Git::Commit)
               Commit.new(commit)
             elsif commit.is_a?(Commit)
               commit
             elsif commit.is_a?(Hashie::Mash)
               commit
             else
               raw_commit = Gitskiff::Git::Commit.find(repo.repository, commit_sha)
               Commit.new(raw_commit)
             end
    self.commit_author_id = commit.author&.id
    self.committed_date = commit.committed_date
  end

  def self.modify!(repo, name, commit_sha, user_id)
    branch = repo.branches.without_deleted.find_by!(name:)
    branch.commit_sha = commit_sha
    branch.deleted_at = nil
    # branch.user_id ||= user_id
    branch.set_commit_info
    branch.save!
    branch
  end

  def self.delete!(repo, name)
    branch = repo.branches.without_deleted.find_by!(name:)
    branch.deleted_at = Time.now
    branch.save!
    branch
  end

  private

  def expire_limit_exceeded_cache
    Rails.cache.delete(CacheKey.branch_name_limit_key(repo_id))
  end
end
