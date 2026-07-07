# frozen_string_literal: true

# == Schema Information
#
# Table name: branches(Branches)
#
#  id                :integer          not null, primary key
#  commit_sha        :string(40)       not null
#  committed_date    :datetime         not null
#  deleted_at        :datetime
#  name              :string(255)      not null
#  protection_source :string           default("none"), not null
#  protection_state  :string           default("none"), not null
#  remark            :string
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  commit_author_id  :integer
#  repo_id           :integer          not null
#  user_id           :integer
#
# Indexes
#
#  branches_repo_id_name_commit_sha_uindex  (repo_id,name,commit_sha) UNIQUE
#  idx_branches_repo_committed              (repo_id,committed_date)
#  idx_branches_repo_deleted                (repo_id,deleted_at)
#  idx_branches_repo_protection_source      (repo_id,protection_source)
#  idx_branches_repo_protection_state       (repo_id,protection_state)
#  idx_branches_repo_updated                (repo_id,updated_at)
#  idx_branches_repo_user                   (repo_id,user_id)
#
class Branch < ActiveRecord::Base
  include Gitskiff::Routes.url_helpers

  enum :protection_state, {
    none:      'none',
    protected: 'protected',
    readonly:  'readonly'
  }, prefix: :protection

  enum :protection_source, {
    none:   'none',
    policy: 'policy',
    manual: 'manual'
  }, prefix: :protection_source

  belongs_to :user,          optional: true
  belongs_to :commit_author, class_name: 'User', optional: true
  belongs_to :repo

  validates :name, :commit_sha, :repo_id, :committed_date, presence: true
  validates :name,   length: { maximum: 250 }
  validates :remark, length: { maximum: 255 }, allow_nil: true
  validates_uniqueness_of :repo_id, scope: [ :name, :deleted_at ]

  scope :only_deleted,            -> { where.not(deleted_at: nil) }
  scope :without_deleted,         -> { where(deleted_at: nil) }
  scope :active,                  -> { where('committed_date >= ?', GitObject::Branch::STALE_BRANCH_THRESHOLD.ago) }
  scope :stale,                   -> { where('committed_date < ?', GitObject::Branch::STALE_BRANCH_THRESHOLD.ago) }
  scope :without_deleted_by_name, ->(name) { without_deleted.where(name:) }
  scope :sort_deleted,            -> { only_deleted.order(deleted_at: :desc) }
  scope :sort_owner,              ->(user_id) { without_deleted.where(user_id:).order(updated_at: :desc) }
  scope :sort_without_deleted,    -> { without_deleted.order(committed_date: :desc) }
  scope :sort_active,             -> { sort_without_deleted.active }
  scope :sort_stale,              -> { without_deleted.stale.order(committed_date: :asc) }
  scope :really_protected,        -> { without_deleted.protection_protected }
  scope :can_not_write,           -> { without_deleted.where.not(protection_state: 'none') }

  after_commit :expire_limit_exceeded_cache
  after_commit :expire_protection_cache

  # ── Protection helpers ───────────────────────────────────────────────────────

  def branch_type            = protection_state
  def branch_type_protected? = protection_protected?
  def branch_type_readonly?  = protection_readonly?
  def branch_type_normal?    = protection_none?

  def effective_policy
    @effective_policy ||= BranchProtectionPolicy.resolve_for(repo, name)
  end

  def really_protected_allow_push?(user, _allow_global_rule = true)
    raise 'Must be really protected branch' unless protection_protected?
    effective_policy&.user_can_push?(user) || false
  end

  def really_protected_allow_merge?(user)
    raise 'Must be really protected branch' unless protection_protected?
    effective_policy&.user_can_merge?(user) || false
  end

  def set_to_normal
    update_columns(protection_state: 'none', protection_source: 'none')
  end

  def set_protected_by_policy
    update_columns(protection_state: 'protected', protection_source: 'policy')
  end

  # ── Branch helpers ───────────────────────────────────────────────────────────

  def attribute = protection_state

  def behind = diverging_commit_counts[0]
  def ahead  = diverging_commit_counts[1]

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

  def default_branch  = repo.default_branch
  def default_branch? = default_branch == name
  def active?         = committed_date >= GitObject::Branch::STALE_BRANCH_THRESHOLD.ago
  def stale?          = !active?

  def archive_path = archive_repo_repository_path(repo, ref: name)
  def commit_path  = repo_commit_path(repo, commit_sha)
  def compare_path = repo_compare_path(repo, default_branch, name)

  def raw_branch
    @raw_branch ||= repo.repository&.find_branch(name)
  end

  def commit
    @commit ||= GitObject::Commit.find(repo.repository, commit_sha)
  end

  def self.clean_invalid_branches(repo)
    branch_names = repo.repository.branches.map(&:name)
    repo.branches.without_deleted.where.not(name: branch_names).update_all(deleted_at: Time.now)
    repo.repository.branches
  end

  def self.add_or_recovery_by!(repo, user_id, name, commit, remark: nil, created_at: Time.now)
    commit_sha = (commit.is_a?(GitObject::Commit) || commit.is_a?(Commit)) ? commit.id : commit
    branch     = repo.branches.without_deleted.find_by(name:)
    branch     = repo.branches.find_or_initialize_by(name:, commit_sha:) unless branch
    branch.remark     = remark
    branch.deleted_at = nil
    branch.user_id    = user_id
    branch.created_at = created_at
    branch.set_commit_info(commit)
    branch.save!
    branch
  end

  def set_commit_info(commit = nil)
    commit = case commit
             when GitObject::Commit then Commit.new(commit)
             when Commit, Hashie::Mash then commit
             else
               Commit.new(GitObject::Commit.find(repo.repository, commit_sha))
             end
    self.commit_author_id = commit.author&.id
    self.committed_date   = commit.committed_date
  end

  def self.modify!(repo, name, commit_sha, _user_id)
    branch = repo.branches.without_deleted.find_by!(name:)
    branch.commit_sha = commit_sha
    branch.deleted_at = nil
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
    Rails.cache.delete(CacheKey.branch_name_limit(repo_id))
  end

  def expire_protection_cache
    Rails.cache.delete(CacheKey.repo_protected_branches(repo_id)) if protection_previously_changed?
  end
end
