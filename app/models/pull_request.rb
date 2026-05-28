# encoding: utf-8

# == Schema Information
#
# Table name: pull_requests(Pull requests)
#
#  id                   :integer          not null, primary key
#  api_review_state     :integer          default("api_review_off")
#  bits                 :integer          default(0), not null
#  cache_bits           :integer          default(0), not null
#  category             :integer          default(0), not null
#  check_state          :integer
#  close_related_ticket :integer          default(1)
#  closed_at            :datetime
#  draft                :boolean          default(FALSE)
#  iid                  :integer
#  lightweight          :boolean          default(FALSE)
#  merge_commit_sha     :string(191)
#  merge_status         :string(191)
#  multiple             :integer          default(0)
#  noteable_count       :integer          default(0)
#  pr_api_review_num    :integer          default(0)
#  pr_assign_num        :integer          default(0), not null
#  pr_test_num          :integer          default(0), not null
#  priority             :integer          default(0)
#  prune_branch         :boolean          default(FALSE)
#  review_score         :integer          default(0), not null
#  review_strategy      :string(191)      default("num"), not null
#  source_branch        :string(255)      not null
#  source_repo          :integer          not null
#  state                :string(191)
#  state_int            :integer
#  target_branch        :string(255)      not null
#  test_state           :integer
#  title                :string(191)
#  created_at           :datetime
#  updated_at           :datetime
#  api_reviewer_id      :integer
#  assignee_id          :integer          default(0)
#  author_id            :integer
#  milestone_id         :integer          default(0)
#  repo_id              :integer          not null
#  revert_id            :integer          default(0), not null
#  team_id              :integer          default(0), not null
#  tester_id            :integer          default(0)
#  updated_by_id        :integer
#
# Indexes
#
#  index_pr_on_milestone_and_state                                 (milestone_id,state)
#  index_pr_on_pid_state_int_tb                                    (repo_id,state_int,target_branch,id)
#  index_pr_tid_state_created_at                                   (team_id,state_int,created_at)
#  index_pull_requests_on_author_id_and_updated_at                 (author_id,updated_at)
#  index_pull_requests_on_created_at                               (created_at)
#  index_pull_requests_on_pid_state_created                        (repo_id,state_int,created_at)
#  index_pull_requests_on_repo_id_and_author_id                    (repo_id,author_id)
#  index_pull_requests_on_repo_id_and_category                     (repo_id,category)
#  index_pull_requests_on_repo_id_and_created_at                   (repo_id,created_at)
#  index_pull_requests_on_repo_id_and_iid                          (repo_id,iid) UNIQUE
#  index_pull_requests_on_repo_id_and_merge_commit_sha             (repo_id,merge_commit_sha,state_int)
#  index_pull_requests_on_repo_id_and_milestone_id                 (repo_id,milestone_id)
#  index_pull_requests_on_repo_id_and_state_int_and_closed_at      (repo_id,state_int,closed_at)
#  index_pull_requests_on_repo_id_and_updated_at                   (repo_id,updated_at)
#  index_pull_requests_on_repo_id_state_target_branch              (repo_id,state,target_branch)
#  index_pull_requests_on_source_repo_and_source_branch            (source_repo,source_branch)
#  index_pull_requests_on_source_repo_and_state_and_source_branch  (source_repo,state,source_branch)
#  index_pull_requests_on_team_id_and_category                     (team_id,category)
#  index_pull_requests_on_team_id_and_repo_id                      (team_id,repo_id)
#  index_pull_requests_on_team_id_and_source_branch                (team_id,source_branch)
#  index_pull_requests_on_team_id_and_state_and_repo_id            (team_id,state,repo_id)
#  index_pull_requests_on_team_id_and_target_branch                (team_id,target_branch)
#  index_pull_requests_on_tester_id                                (tester_id)
#

require_relative '../models/commit'
require_relative '../../lib/static_model'

class PullRequest < ActiveRecord::Base
  include Issuable
  include InternalId

  include Reaction::Reactionable
  include HasCodeOwnerReviewers
  include HasAssigns
  include CommitLinkTicket
  include HasDiffPositions
  include ReadonlyPullRequest
  include Bitfields
  NO_SET = 0

  NO_NEED_STATE = 0
  NEED_STATE = 1
  PASS_STATE = 2

  API_MERGE =     'api_merge'.freeze
  WEB_MERGE =     'web_merge'.freeze
  COMMIT_MERGE =  'commit_merge'.freeze
  FILTER_STATE = %w[all opened merged closed].freeze

  bitfield :bits, 2 ** 0 => :squash_merge_choose
  bitfield :cache_bits, 2 ** 0 => :ref_pull_requests_exists

  max_paginates_per 300

  attr_accessor :body, :label_ids, :label_names, :skip_labels
  # Temporary fields to store compare vars
  # when creating new merge request
  attr_accessor :can_be_created, :merge_by_things, :cared_tickets, :stale_label_ids, :stale_related_ticket_ids
  attr_accessor :merge_type, :is_appoint_review, :is_appoint_test

  belongs_to :source, foreign_key: 'source_repo', class_name: 'Repo'

  alias_method :target_repo, :repo
  alias_method :source_repo, :source
  alias_attribute :notes_count, :noteable_count

  belongs_to :assigned_user, foreign_key: 'assignee_id', class_name: 'User'
  belongs_to :test_user, foreign_key: 'tester_id', class_name: 'User'
  has_many :api_reviewers, -> { where("\"pull_request_assigns\".assign_type = 'api_review'") }, through: :assigns, source: :user
  has_many :assign_users, -> { where("\"pull_request_assigns\".assign_type = 'assign'") }, through: :assigns, source: :user
  has_many :test_users, -> { where("\"pull_request_assigns\".assign_type = 'test'") }, through: :assigns, source: :user

  has_many :task_assignments, as: :targetable, dependent: :delete_all
  has_many :related_ticket_tasks, -> { where({ targetable_type: 'Ticket', task_type: 'relatedticket' }) }, as: :assignmentable, class_name: 'TaskAssignment'
  has_many :related_tickets, through: :related_ticket_tasks, source: :targetable, source_type: 'Ticket'
  has_many :notes, class_name: 'Note', as: :noteable
  has_many :root_diff_notes, -> { where(ancestry: nil).where.not(diff_position_id: nil) }, class_name: 'Note', as: :noteable
  has_many :diff_positions, dependent: :destroy, inverse_of: :pull_request

  has_many :operate_logs, as: :target, dependent: :delete_all
  has_many :pass_review_logs, -> { pass_review.order(:id) }, as: :target, class_name: 'OperateLog'
  has_one  :merged_log, -> { merged_pr }, as: :target, class_name: 'OperateLog'

  has_many :label_pull_request_refs, class_name: 'LabelPullRequestRef', foreign_key: 'pull_request_id', dependent: :delete_all
  has_many :labels, through: :label_pull_request_refs, class_name: 'Label', source: :label
  has_many :pull_request_reviews, dependent: :destroy
  has_many :conversations, foreign_key: 'pull_request_id', dependent: :destroy, class_name: 'PullRequestConversation'
  has_many :pull_request_blocks, dependent: :destroy
  has_many :ref_pull_requests, through: :pull_request_blocks, class_name: 'PullRequest', foreign_key: 'ref_pull_request_id', dependent: :destroy

  has_one :pull_request_info, dependent: :destroy, inverse_of: :pull_request
  has_one :lite_pull_request_info, -> { select(PullRequestInfo.column_names - %w[st_commits st_diffs]) }, class_name: 'PullRequestInfo'
  include AASM

  aasm column: :state, whiny_transitions: false do
    state :opened, initial: true
    state :reopened
    state :closed
    state :merged

    event :close, after: :after_close do
      transitions from: [ :reopened, :opened ], to: :closed
    end

    event :merge, after: :after_merge do
      transitions from: [ :reopened, :opened ], to: :merged
    end

    event :reopen do
      transitions from: :closed, to: :opened
    end
  end

  STATE_INT = {
    opened: 40,
    reopened: 30,
    merged: 20,
    closed: 10
  }.with_indifferent_access

  aasm :merge_status, column: :merge_status, whiny_transitions: false do
    state :unchecked, initial: true
    state :can_be_merged
    state :cannot_be_merged
    state :can_be_resolve
    state :resolving
    state :resolved_timeout

    event :mark_as_unchecked do
      transitions from: [ :can_be_merged, :cannot_be_merged, :can_be_resolve, :resolving, :resolved_timeout ], to: :unchecked
    end

    event :mark_as_mergeable do
      transitions from: [ :unchecked, :resolving ], to: :can_be_merged
    end

    event :mark_as_unmergeable do
      transitions from: [ :unchecked, :resolving ], to: :cannot_be_merged
    end

    event :mark_as_resolveable do
      transitions from: :unchecked, to: :can_be_resolve
    end

    event :mark_as_resolving do
      transitions from: :can_be_resolve, to: :resolving
    end

    event :mark_as_resolved_timeout do
      transitions from: :resolving, to: :resolved_timeout
    end
  end

  enum :check_state, { check_off: NO_NEED_STATE, check_pending: NEED_STATE, check_approved: PASS_STATE }, prefix: :check_state

  aasm :check_state, column: :check_state, enum: true, whiny_transitions: false do
    state :check_off, initial: true
    state :check_pending
    state :check_approved

    event :start_check do
      transitions from: :check_off, to: :check_pending
    end

    event :stop_check do
      transitions from: :check_pending, to: :check_off
    end

    event :check_pass do
      transitions from: :check_pending, to: :check_approved
    end

    event :re_check, after: -> { NotificationWorker.perform_async(:pull_request, action: :assign, actor: author_id, target_id: id) } do
      transitions from: :check_approved, to: :check_pending
    end
  end

  enum :test_state, { test_off: NO_NEED_STATE, test_pending: NEED_STATE, test_approved: PASS_STATE }, prefix: :test_state

  aasm :test_state, column: :test_state, enum: true, whiny_transitions: false do
    state :test_off, initial: true
    state :test_pending
    state :test_approved

    event :test_pass do
      transitions from: :test_pending, to: :test_approved
    end

    event :re_test, after: -> { NotificationWorker.perform_async(:pull_request, action: :test, actor: author_id, target_id: id) } do
      transitions from: :test_approved, to: :test_pending
    end
  end

  enum :api_review_state, { api_review_off: NO_NEED_STATE, api_review_pending: NEED_STATE, api_review_approved: PASS_STATE }, prefix: :api_review_state

  aasm :api_review_state, column: :api_review_state, enum: true, whiny_transitions: false do
    state :api_review_off, initial: true
    state :api_review_pending
    state :api_review_approved

    event :api_review_pass do
      transitions from: :api_review_pending, to: :api_review_approved
    end

    event :re_api_review, after: -> { NotificationWorker.perform_async(:pull_request, action: :api_review, actor: author_id, target_id: id) } do
      transitions from: :api_review_approved, to: :api_review_pending
    end
  end

  before_save :on_pr_before_save
  after_create :on_pr_after_create
  after_save :on_pr_after_save
  after_update :on_pr_after_update
  after_destroy :on_pr_after_destroy
  after_commit :on_pr_commit
  before_save :sync_state_int

  validates :source_repo, presence: true
  validates :source_branch, presence: true
  validates :target_branch, presence: true
  validate :can_create_pull_requests, on: :create
  validate :non_duplicate_pull
  validate :milestone_validate
  validate :assignee_id_validate
  validate :tester_id_validate
  validate :check_state_validate
  validate :test_state_validate
  validate :api_review_state_validate

  after_commit :update_repo_pr_statistic

  scope :opened, -> { where(state_int: STATE_INT[:opened]) }

  scope :reopened, -> { where(state_int: STATE_INT[:reopened]) }

  scope :merged, -> { where(state_int: STATE_INT[:merged]) }

  scope :closed, -> { where(state_int: STATE_INT[:closed]) }

  scope :by_branch, ->(branch_name) { where('source_branch LIKE :branch OR target_branch LIKE :branch', branch: branch_name) }
  scope :authored, ->(user) { where(author_id: user) }
  scope :assigned, ->(user) { joins(:assigns).where("assign_type = 'assign' AND user_id = ?", user.id) }
  scope :tested, ->(user) { joins(:assigns).where("assign_type = 'test' AND user_id = ?", user.id) }
  scope :cared, ->(user) {
      joins(:assigns)
        .where(pull_request_assigns: { user_id: user&.id })
        .distinct
  }
  scope :assigned_or_test, ->(user_id) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type IN (?)', user_id, [ 'assign', 'test' ]) }
  scope :assigned_to, ->(user_id, type) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type = ?', user_id, type) }
  scope :related_to_me, ->(user_id) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type IN (?)', user_id, [ 'create', 'assign', 'test' ]).uniq }
  scope :by_milestone, ->(milestone) { where(milestone_id: milestone) }
  scope :filter_assigns, ->(pull_requests, assignee: nil, tester: nil, api_reviewer: nil) do
    return if !assignee.present? && !tester.present? && !api_reviewer.present?

    pr_ids = []
    ids = pull_requests.pluck(:id)
    add_pr_ids = ->(ids) { pr_ids.empty? ? pr_ids = ids : pr_ids &= ids }
    if assignee.present?
      opts = { assign_type: 'assign' }
      opts[:user_id] = assignee if assignee.to_i != 0
      pr_ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      pr_ids = ids - pr_ids if assignee.to_i == 0
    end
    if tester.present?
      opts = { assign_type: 'test' }
      opts[:user_id] = tester if tester.to_i != 0
      tester_pr_ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      tester_pr_ids = ids - tester_pr_ids if tester.to_i == 0
      add_pr_ids.call(tester_pr_ids)
    end
    if api_reviewer.present?
      opts = { assign_type: 'api_review' }
      opts[:user_id] = api_reviewer if api_reviewer.to_i != 0
      api_review_pr_ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      api_review_pr_ids = ids - api_review_pr_ids if api_reviewer.to_i == 0
      add_pr_ids.call(api_review_pr_ids)
    end
    where(id: pr_ids)
  end

  # Closed scope for pull request should return
  # both merged and closed mr's
  scope :belongs_team, ->(team) { where(pull_requests: { team_id: team.id }) }
  scope :not_in_team, -> { where(pull_requests: { team_id: 0 }) }
  scope :with_public, -> { joins('INNER JOIN repos as proj ON proj.id = "pull_requests".repo_id').where('proj.visibility = ?', 'public') }
  scope :not_internal_repo, -> { joins('INNER JOIN repos  ON repos.id = "pull_requests".repo_id').where('"pull_requests".team_id = ? OR repos.visibility = ?', 0, 'public') }
  scope :belongs_public_or_internal, -> { joins(:repo).where("\"repos\".visibility IN ('public', 'internal') AND repos.parent_id > -1") }
  scope :active, -> { where(state_int: [ STATE_INT[:opened], STATE_INT[:reopened] ]) }
  scope :with_states, ->(*states) { where(state: states.flatten.map(&:to_s)) }
  scope :with_merge_status, ->(*statuses) { where(merge_status: statuses.flatten.map(&:to_s)) }
  scope :with_check_state, ->(*states) { where(check_state: states.flatten.map { |s| check_states[s.to_s] }) }
  scope :with_test_state, ->(*states) { where(test_state: states.flatten.map { |s| test_states[s.to_s] }) }
  scope :with_api_review_state, ->(*states) { where(api_review_state: states.flatten.map { |s| api_review_states[s.to_s] }) }

  delegate :st_commits, :commits_count, :diffs_real_size, :diffs_overflow?, :viewed_file?, :update_viewed_file, to: :pull_request_info, allow_nil: true
  MULTIPLE = {
    default_none_reviewer: 0x1,
    default_none_tester: 0x2,
    default_none_api_reviewer: 0x4
  }

  MULTIPLE.each do |key, value|
    define_method "#{key}?" do
      self.multiple & value == value
    end

    define_method "#{key}=" do |bool|
      self.multiple = self.multiple ^ value if self.send("#{key}?") != !!bool
    end
  end

  class << self
    def pr_ids_set_cache_key(repo_id, assign_type, is_group = nil, group_id = nil)
      is_group ? "group_#{group_id}_#{assign_type}_pr_ids_set_key" : "repo_#{repo_id}_#{assign_type}_pr_ids_set_key"
    end

    def expire_pr_ids_set_cache(repo_ids, assign_type, is_group = nil, group_id = nil)
      keys = []
      repo_ids.each do |id|
        keys << pr_ids_set_cache_key(id, assign_type, is_group, group_id)
      end
      Rails.cache.delete_multi(Array(keys)) if keys.present?
    end

    def pr_ids_set_with_cache(repo_id, assign_type, is_group = nil, group_id = nil)
      Rails.cache.fetch(pr_ids_set_cache_key(repo_id, assign_type, is_group, group_id), expires_in: 1.day) do
        PullRequestAssign.where(repo_id:, assign_type:).uniq.pluck(:user_id)
      end
    end

    def users_with_cache(repo_id, assign_type, is_group = nil, group_id = nil)
      user_ids = pr_ids_set_with_cache(repo_id, assign_type, is_group, group_id)
      begin
        User.where(id: user_ids)
      rescue
        ids = repo_id.is_a?(Array) ? repo_id : [ repo_id ]
        expire_pr_ids_set_cache(ids, assign_type, is_group, group_id)
        User.where(id: user_ids)
      end
    end

    def find_by_id(id)
      find_by(id: id.to_i)
    rescue RangeError => ex
      Gitskiff::AppLogger.error("#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}")
      nil
    end

    def find_by_repo_id(repo_id, id)
      pr = find_by_id(id)
      pr&.repo_id == repo_id ? pr : nil
    end

    def find_by_repo_id!(repo_id, id)
      pr = find_by_repo_id(repo_id, id)
      pr.present? ? pr : raise(ActiveRecord::RecordNotFound.new)
    end

    def find_by_repo_iid(repo_id, iid)
      find_by(repo_id: repo_id.to_i, iid: iid.to_i)
    rescue RangeError => ex
      Gitskiff::AppLogger.error("#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}")
      nil
    end

    def find_by_repo_iid!(repo_id, iid)
      pr = find_by_repo_iid(repo_id, iid)
      pr.present? ? pr : raise(ActiveRecord::RecordNotFound.new)
    end

    def tagged_with_labels(labels)
      pull_requests = self.joins('INNER JOIN "label_pull_request_refs" ON "label_pull_request_refs"."pull_request_id" = "pull_requests"."id"
                          INNER JOIN "labels" ON "labels"."id" = "label_pull_request_refs"."label_id"')
      pull_requests = pull_requests.where(labels: { name: labels })
    end

    def tagged_with_label_ids(ids)
      ids = ids.is_a?(Array) ? ids : ids.split(',')
      ids = ids.take(20)
      self.joins(:label_pull_request_refs).where(label_pull_request_refs: { label_id: ids })
    end
  end

  def num_strategy?
    self.review_strategy == ::PrReviewRule::NUM
  end

  def score_strategy?
    self.review_strategy == ::PrReviewRule::SCORE
  end

  def source_branch
    lightweight? ? 'N/A' : super
  end

  def title
    real_title = super()
    lightweight? ? "#{'\'\'Lightweight PR\'\':'}#{real_title}" : real_title
  end

  def check_runs
    return @check_runs if defined?(@check_runs)

    @check_runs = repo.check_runs.where(head_sha:).latest.to_a

    if current_protection_rule&.strict?
      (current_protection_rule.contexts || []).each do |check_name|
        if check = @check_runs.find { |check| check.name == check_name }
          check.strict = true
        else
          @check_runs << repo.check_runs.build(name: check_name, status: :expected, strict: true, head_sha:)
        end
      end
    end

    @check_runs
  end

  def check_failed?
    check_runs.any? { |check| check.strict && !check.passed? }
  end

  %w[body].each do |method|
    define_method method do
      eval("@#{method} ||= pull_request_info.try('#{method}')")
    end

    define_method "#{method}_from_lite_info" do
      eval("@#{method}_from_lite_info ||= lite_pull_request_info.try('#{method}')")
    end

    define_method "#{method}_before_type_cast" do
      pull_request_info.try("#{method}_before_type_cast")
    end

    define_method "#{method}_changed?" do
      send(method) != pull_request_info.try(method)
    end

    define_method "#{method}_was" do
      pull_request_info.try(method)
    end

    define_method "#{method}_change" do
      [ pull_request_info.try(method), send(method) ] if pull_request_info.try(method) != send(method)
    end
  end

  def can_create_pull_requests
    unless target_repo.pull_requests_enabled?
      self.errors.add(:base, 'The target repository has closed the Pull Request request. Failed to create the Pull Request.')
    end
  end

  def non_duplicate_pull
    return true unless new_record?

    self.errors.add(:base, 'The Pull Request from the current branch to the target repository already exists. Would you like to switch to a different branch?') if duplicate_pull
  end

  def source_repo_owner_name
    User.joins('left join repos on repos.creator_id=users.id').where('repos.id= ?', source_repo).pluck(:name)
  end

  def duplicate_pull
    return false if lightweight?

    PullRequest.find_by(
      state: :opened,
      repo_id: self.repo_id,
      target_branch: self.target_branch,
      source_repo: self.source_repo,
      source_branch: self.source_branch
    )
  end

  def need_check_mergeability?
    unchecked? || resolving?
  end

  def check_mergeability(recheck: false)
    mark_as_mergeable if merged? && unchecked?
    return unless opened?
    return unless unchecked? || recheck

    PullRequests::MergeabilityCheckService.new(self).execute
  end

  def source_can_be_merged?
    if unchecked?
      compare.can_be_merged?
    else
      can_be_merged?
    end
  end

  def reload_code
    pull_request_info.save_git_content

    @diff_refs = nil
    @compare = nil
    @commits = nil

    check_mergeability(recheck: true)
  rescue => e
    info = {
      repo: target_repo.path_with_namespace,
      id:,
      iid:,
      message: e.message
    }
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}, #{self.id}, #{info.to_json}"

    self.pull_request_info ||= PullRequestInfo.find_or_create_by(pull_request_id: id)
    raise e
  end

  def pull_head
    "#{Gitskiff::Git::PULL_REF_PREFIX}#{self.iid}/head"
  end

  def fetch_ref!
    return if lightweight?

    target_repo.repository.fetch_source_branch!(source_repo.repository, source_branch, pull_head)
  rescue Gitskiff::Git::Repository::GitError => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}, #{self.id}, #{e.message}"
    if opened? && e.message.include?("couldn't find remote ref")
      update(state_event: 'close')
    else
      raise e
    end
  end

  def merge_by_commit(user_id, commit_id)
    update_columns(updated_by_id: user_id, merge_commit_sha: commit_id)
    self.merge # event->merged
    mark_as_mergeable if unchecked?
  end

  def merge_reference_name
    "#{Gitskiff::Git::PULL_REF_PREFIX}#{self.iid}/MERGE"
  end

  def merge_commit
    @merge_commit ||= repo.repository.commit(merge_commit_sha) if merge_commit_sha
  end

  def head_commit
    return @head_commit if defined?(@head_commit)

    @head_commit = repo.repository.commit(pull_head)
    return @head_commit unless @head_commit.nil?

    fetch_ref! rescue nil
    @head_commit = repo.repository.commit(pull_head)
  end

  def tester
    User.find_by_id tester_id
  end

  def saved?
    id && persisted?
  end

  def raw_compare
    if merged?
      Gitskiff::Git::Compare.new(
        target_repo.repository.raw_repository,
        diff_refs.base_sha,
        diff_refs.head_sha,
        straight: false)
    elsif saved? || lightweight?
      Gitskiff::Git::Compare.new(
        target_repo.repository.raw_repository,
        target_repo_branch,
        pull_head,
        straight: false)
    elsif can_be_created
      target_repo.repository.compare_source_branch(
        target_branch,
        source_repo.repository,
        source_branch,
        straight: false)
    end
  end

  def compare
    @compare ||= Compare.new(raw_compare, target_repo, straight: false)
  end

  def merged_event
    self.repo.events.where(target_id: self.id, target_type: 'PullRequest', action: Event::MERGED).last
  end

  def closed_event
    self.repo.events.where(target_id: self.id, target_type: 'PullRequest', action: Event::CLOSED).last
  end

  def commits(pagination_params = {})
    @commits ||= {}
    @commits[pagination_params] ||= begin
      if saved? && st_commits.present? && st_commits.length < PullRequestInfo::PER_PAGE_COMMIT_COUNT
        limit = pagination_params[:limit].to_i
        commits = limit.positive? ? load_commits[0...limit] : load_commits
        Commit.decorate(commits, repo)
      else
        compare.commits(pagination_params)
      end
    end
  end

  def gitaly_commit_count
    @commit_count ||= compare.commit_count
  end

  def load_commits
    (pull_request_info&.st_commits || []).map do |commit_hash|
      Gitskiff::Git::Commit.new(repo.repository.raw_repository, commit_hash)
    end
  end

  def pr_and_commit_notes
    commit_ids = commits.map(&:id).to_s.gsub(/\[|\]/, '')
    commit_ids = '00' if commit_ids.blank?
    notes = Note.find_by_sql("SELECT * FROM notes where (noteable_type = 'PullRequest' AND noteable_id = #{id}) UNION SELECT * FROM notes WHERE (noteable_type = 'Commit' AND commit_id IN (#{commit_ids}) AND repo_id = #{repo_id}) ORDER BY id DESC, created_at DESC")
  end

  def pr_notes
    Note.where("(noteable_type = 'PullRequest' AND noteable_id = :pr_id)", pr_id: id)
  end

  def target_normal_branch?
    target_protected_branch.nil? || target_protected_branch&.normal?
  end

  def target_protected_can_merge?(current_user)
    target_protected_branch&.really_protected_allow_merge?(current_user)
  end

  def source_protected_branch?
    source_protected_branch&.protected?
  end

  def target_protected_branch?
    target_protected_branch&.protected?
  end

  def current_protection_rule
    target_protected_branch&.current_protection_rule
  end

  def target_readonly_branch?
    target_protected_branch&.is_readonly?
  end

  def source_protected_branch
    @source_protected_branch ||= source_repo.fetch_protected_branch_by_name(source_branch)
  end

  def target_protected_branch
    @target_protected_branch ||= repo.fetch_protected_branch_by_name(target_branch)
  end

  def target_repo_branch
    @target_repo_branch ||= Gitskiff::Git::BRANCH_REF_PREFIX + target_branch
  end

  def target_branch_exists?
    target_repo.repository.expire_branches_cache
    target_repo.repository.branch_exists?(target_branch)
  end

  def source_branch_exists?
    if lightweight?
      source_repo.repository.ref_exists?(pull_head)
    else
      source_repo.repository.expire_branches_cache
      source_repo.repository.branch_exists?(source_branch)
    end
  end

  def valid_diffs?
    return true if new_record?
    diff_refs.complete? && !pull_request_info.broken_diffs?
  end

  def diff_refs
    @diff_refs ||= if pull_request_info.try(:diff_refs_valid?)
      pull_request_info.diff_refs
                   else
      repository_diff_refs
                   end
  end

  def diff_refs_from_lite_info
    @diff_refs_from_lite_info ||= if lite_pull_request_info.try(:diff_refs_valid?)
      lite_pull_request_info.diff_refs
                                  else
      repository_diff_refs
                                  end
  end

  def raw_diffs(options = {})
    raw = pull_request_info.st_diffs || []

    if pull_request_info.broken_diffs?
      Gitskiff::Git::DiffCollection.new([])
    elsif raw.respond_to?(:map)
      Gitskiff::Git::DiffCollection.new(raw, options)
    else
      Gitskiff::Git::DiffCollection.new([])
    end
  end

  # FIXME: new_record and persisted should return same object
  def diffs(diff_options = {})
    return compare.diffs(diff_options) if new_record?

    head_sha = diff_options.delete(:head_sha)
    head_sha = self.diff_refs.head_sha if head_sha.nil?
    if head_sha.present? && commits.any? { |c| c.id.start_with?(head_sha) }
      base_sha = diff_options.delete(:base_sha) || diff_refs.base_sha

      CompareService.new(repo, head_sha).execute(repo, base_sha, base_sha:).diffs(diff_options)
    else
      Gitskiff::Diff::FileCollection::PullRequest.new(self, diff_options:)
    end
  end

  def changed_file_paths
    cache_key = "pr_changed_files.#{repo_id}.#{diff_refs.base_sha}.#{diff_refs.head_sha}"
    Rails.cache.fetch(cache_key) do
      diff_deltas = repo.repository.raw_repository.diff_deltas(
        diff_refs.base_sha,
        diff_refs.head_sha
      )
      diff_deltas.map { |delta| delta.to_path.presence || delta.from_path }
    end
  end

  def to_diff
    return unless diff_refs.complete? && diff_refs.base_sha

    repo.repository.diff_text(diff_refs.base_sha, diff_refs.head_sha)
  end

  def to_patch(encode_email_headers = true)
    return unless diff_refs.complete? && diff_refs.base_sha

    repo.repository.format_patch(diff_refs.base_sha, diff_refs.head_sha, encode_email_headers)
  end

  def self.close_with_branch_and_repo_id(branch, repo_id, user)
    prs = PullRequest.where(state: 'opened', repo_id:, target_branch: branch)
    prs |= PullRequest.where(state: 'opened', source_repo: repo_id, source_branch: branch)
    prs.each { |pr| pr.update(updated_by_id: user.try(:id), state_event: 'close') }
  end

  def commet_by_commit(current_user, commit_id, message)
    Note.create_comment_note_to_subject(self, current_user, commit_id, message)
  end

  def need_close_related_ticket?
    !self.close_related_ticket.zero?
  end

  def in_team?
    self.repo.in_team?
  end

  def team_id
    self.repo.team_id
  end

  def team
    self.repo.team
  end

  def is_opened?
    self.opened? || self.reopened?
  end

  def opened?
    'opened' == state || 'reopened' == state
  end

  def clone_url(type = 'http')
    get_clone_url = (type == 'http') ? :http_url_to_repo : :ssh_url_to_repo
    http_url = repo.send(get_clone_url)
    "git fetch #{http_url} pull/#{iid}/head:pr_#{iid}"
  end

  def milestone_validate
    self.milestone_id ||= NO_SET
    return unless milestone_id_changed?
    return if milestone_id == NO_SET
    errors.add("#{'Milestone does not exist'}", '') unless repo.milestones.exists?(id: milestone_id)
  end

  def need_some_review?
    need_check? || need_test? || need_api_review?
  end

  def pr_blocks_merged?
    return true if !ref_pull_requests_exists?

    ref_pull_requests_state_with_cache[:merged_count] == ref_pull_requests_state_with_cache[:total_count]
  end

  def can_merge_check?(opts = {})
    draft_status = opts[:include_draft] ? !draft : true
    already_check? && already_test? && already_api_review? && draft_status && pr_blocks_merged?
  end

  def can_merge?(opts = {})
    opened? && can_be_merged? && can_merge_check?(opts)
  end

  def review?
    self.pull_request_reviews.reviewed.exists?
  end

  def create_operation_log(type, log_message = nil)
    if %w[milestone assignee tester].include?(type)
      if self.send("#{type}_id").to_i > 0
        operated_by = self.send(type)
        comment = type == 'milestone' ? operated_by.try(:title) : operated_by.try(:name)
        state_type = OperateLog.const_get("SET_#{type.upcase}")
      elsif self.send("#{type}_id_was").to_i > 0
        state_type = OperateLog.const_get("UNSET_#{type.upcase}")
      end

    elsif type == OperateLog::PUSH || type == OperateLog::FORCE_PUSH || type == OperateLog::REOPENED_ACTION || type == OperateLog::CHANGE_TARGET_BRANCH_STR
      comment_arr = []
      comment_arr << 'uncheck' if self.check_state == PASS_STATE
      comment_arr << 'untest' if self.test_state == PASS_STATE
      comment_arr << 'unapireview' if self.api_review_state == PASS_STATE
      comment = comment_arr.join('_')
    elsif type === OperateLog::MERGED_ACTION
      comment = self.merge_by_things
    elsif %w[add_block_pr remove_block_pr check_pass check_over].include?(type)
      after_change_value = log_message
    end

    state_type ||= OperateLog.const_get("#{type.upcase}")
    operated_by ||= nil
    comment ||= nil
    @operate_log = OperateLog.create_operation_log(self, self.updated_by_id, operated_by, comment, state_type)

    if %w[add_block_pr remove_block_pr check_pass check_over].include?(type)
      return @operate_log.update(after_change_value:)
    end

    if type == 'update_body'
      log = {
        before_change_value: self.pull_request_info&.body || '',
        after_change_value: self.body
      }
      return @operate_log.update(log)
    end

    changes_map = self.changes.presence || self.previous_changes.presence || {}
    return if changes_map.blank?
    changes_map.each do |key, value|
      next unless %w[title milestone_id].include?(key)
      log = {}
      case key
      when 'title'
        log[:before_change_value], log[:after_change_value] = value
      when 'milestone_id'
        log[:before_change_id], log[:after_change_id] = value
        log[:change_type] = 'Milestone'
        if OperateLog::NOT_SET.exclude?(log[:before_change_id])
          log[:before_change_value] = Milestone.find(log[:before_change_id]).send('title')
        end
        if OperateLog::NOT_SET.exclude?(log[:after_change_id])
          log[:after_change_value] = Milestone.find(log[:after_change_id]).send('title')
        end
      end
      @operate_log.update(log)
    end
  end

  def add_relate_ticket(link_ticket, user = updated_by)
    old_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    self.stale_related_ticket_ids = old_ticket_ids
    if add_relate_ticket_by_id(link_ticket.id, user)
      self.touch
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')

    end
  end

  def add_relate_ticket_by_id(link_ticket_id, user = updated_by)
    unless related_ticket_tasks.find_by_targetable_id(link_ticket_id)
      related_ticket_tasks.create(targetable_id: link_ticket_id, operated_id: user.try(:id))
    end
  end

  def remove_relate_ticket(link_ticket, user)
    old_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    self.stale_related_ticket_ids = old_ticket_ids
    if task = related_ticket_tasks.find_by_targetable_id(link_ticket.id)
      task.destroy(user)
      self.touch
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')
    end
  end

  def add_blocking_prs(select_ref_pull_requests)
    select_ref_pull_requests.each do |ref_pull_request|
      pull_request_blocks.find_or_initialize_by(ref_pull_request:)
    end
  end

  def remove_blocking_prs(select_ref_pull_requests = nil)
    return pull_request_blocks.destroy_all if select_ref_pull_requests.blank?

    pull_request_blocks.where.not(ref_pull_request: select_ref_pull_requests).destroy_all
  end

  def labels
    LabelPullRequestRef.labels_with_cache(self)
  end

  def pull_request_reviews_with_cache
    PullRequestReview.review_with_caches(self)
  end

  def reviews_with_state(state, author_id: nil, review_id: nil, sort_by_id: nil)
    reviews = self.pull_request_reviews_with_cache
    if author_id.present?
      reviews.select! { |review| review.state == state && review.author_id == author_id.to_i }
    elsif review_id.present?
      reviews.select! { |review| review.state == state && review.id == review_id.to_i }
    else
      reviews.select! { |review| review.state == state }
    end
    if sort_by_id.present?
      self_review = reviews.find { |review| review.author_id == sort_by_id.to_i }
      return reviews unless self_review.present?
      reviews.delete(self_review)
      reviews.unshift(self_review)
    end
    reviews
  end

  def destroy_source_branch
    return unless prune_branch
    return update(state_event: 'close') if lightweight?

    result = ::Branches::DestroyService.new(source_repo, author)
               .execute(source_branch, ref_pr_id: id)
    result[:status] == :success
  end

  def set_auto_pr_key
    Rails.cache.write("auto_create_pr:prid:#{id}", 1, expires_in: 1.hour)
  end

  def del_auto_pr_key
    Rails.cache.delete("auto_create_pr:prid:#{id}")
  end

  def exists_auto_pr_key?
    Rails.cache.exist?("auto_create_pr:prid:#{id}")
  end


  def target_branch_sha
    @target_branch_sha ||= if merged?
      merge_commit&.parent_id
                           else
      target_repo.repository.find_branch(target_branch)&.target
                           end
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    nil
  end

  def head_sha
    pull_request_info&.head_commit_sha.presence || pull_head_sha
  end

  def ref_pull_request_ids
    @ref_pull_request_ids ||= Rails.cache.fetch(CacheKey.ref_pull_request_ids(id), expires_in: 1.day) do
                                ref_pull_requests.order(id: :desc).ids
                              end
  end

  def ref_pull_requests_state_with_cache
    total_count = ref_pull_request_ids.size
    ref_pull_request_states = PullRequest.find(ref_pull_request_ids).map(&:state)
    ref_pull_requests_count = lambda do |state|
                                ref_pull_request_states.select { |ref_pull_request_state| ref_pull_request_state == state }.size
                              end
    opened_count = ref_pull_requests_count.call('opened')
    merged_count = ref_pull_requests_count.call('merged')
    closed_count = ref_pull_requests_count.call('closed')
    { total_count:, opened_count:, closed_count:, merged_count: }
  end

  private

  def after_close
    NotificationWorker.perform_async(:pull_request, action: :close, actor: updated_by_id, target_id: id)
    update_column(:closed_at, Time.now)
    EventCreateService.create_activity(self, Event::CLOSED)
  end

  def after_merge
    NotificationWorker.perform_async(:pull_request, action: :merge, actor: updated_by_id, target_id: id)
    update_column(:closed_at, Time.now)
    if need_close_related_ticket?
      ticket_notes = []
      related_tickets.each do |ticket|
        ticket_notes.push("##{ticket.ident}") unless ticket.close_by_pull_request(self)
      end
      pr_create_note_for_ticket_closed_failed(self, ticket_notes)
    end
    return if merged_event
    EventCreateService.create_activity(self, Event::MERGED, (instance_variable_get(:@user_id) || updated_by_id rescue nil))
  end

  def update_repo_pr_statistic
    return if destroyed_by_association.present?

    pstat = RepoPrStatistic.find_or_initialize_by(repo_id:)

    if transaction_include_any_action?([ :create ])
      case self.state
      when 'opened'
        pstat.increment!(:opened_pr_count)
      when 'merged'
        pstat.increment!(:merged_pr_count)
      when 'closed'
        pstat.increment!(:closed_pr_count)
      end
    elsif transaction_include_any_action?([ :update ])
      previous_state, current_state = previous_changes['state']
      if previous_state.present? && current_state != previous_state
        case current_state
        when 'opened'
          pstat.increment!(:opened_pr_count)
          pstat.decrement!(:closed_pr_count) if previous_state == 'closed' && pstat.closed_pr_count.positive?
        when 'merged'
          pstat.increment!(:merged_pr_count)
          pstat.decrement!(:opened_pr_count) if previous_state == 'opened' && pstat.opened_pr_count.positive?
        when 'closed'
          pstat.increment!(:closed_pr_count)
          pstat.decrement!(:opened_pr_count) if previous_state == 'opened'  && pstat.opened_pr_count.positive?
        end
      end
    elsif transaction_include_any_action?([ :destroy ])
      case self.state
      when 'opened'
        pstat.decrement!(:opened_pr_count) if pstat.opened_pr_count.positive?
      when 'merged'
        pstat.decrement!(:merged_pr_count) if pstat.merged_pr_count.positive?
      when 'closed'
        pstat.decrement!(:closed_pr_count) if pstat.closed_pr_count.positive?
      end
    end
  end

  def pull_head_sha
    head_commit&.id
  end

  def source_branch_sha
    @source_branch_sha ||= if merged?
      merge_commit.merge_commit? ? merge_commit.parent_ids.last : merge_commit.id
                           elsif lightweight?
      pull_head_sha
                           else
      new_record? ? compare.head.id : pull_head_sha
                           end
  rescue => ex
    Gitskiff::AppLogger.error "#{self.class.name}##{__method__}; #{ex.class}: #{ex.message}"
    nil
  end

  def branch_merge_base_sha
    @branch_merge_base_sha ||= if target_branch_sha && source_branch_sha
      target_repo.repository.merge_base(target_branch_sha, source_branch_sha)
                               end
  end

  def repository_diff_refs
    Gitskiff::Diff::DiffRefs.new(
      base_sha:  branch_merge_base_sha,
      start_sha: target_branch_sha,
      head_sha:  source_branch_sha
    )
  end

  def sync_state_int
    self.state_int = STATE_INT[self.state] if self.state_changed?
  end

  def on_pr_before_save
    self.title &&= self[:title]&.strip_4bytes
    self.body  &&= body.strip_4bytes
    self.priority ||= 0
    self.team_id = repo.team_id
  end

  def on_pr_after_create
    assigns.find_or_create_by(assign_type: 'create', user_id: author_id)
    # ActivityObserver
    EventCreateService.create_activity(self, Event.determine_action(self))
  end

  def on_pr_after_save
    unless skip_labels
      if label_ids.is_a?(Array)
        pr_update_label_ids
      elsif label_names.is_a?(Array)
        pr_update_label_names
      end
    end

    pr_attributes_change
    pr_update_infos
    pr_sync_update_assign
  end

  def on_pr_after_update
    create_operation_log('update_title') if title_changed?
    create_operation_log('update_body') if body_changed?
  end

  def on_pr_after_destroy
    UserNotification.where(target_type: 'PullRequest', target_id: id.to_s).delete_all
    NoteWorker.perform_async(:delete_notes, pull_request_id: id)
  end

  def on_pr_commit
    if transaction_include_any_action?([ :create ])
      proj = repo
      PullRequestInfo.find_or_create_by(pull_request_id: id)
      NotificationWorker.perform_async(:pull_request, action: :new, actor: updated_by_id, target_id: id)
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    elsif transaction_include_any_action?([ :update ])
      changed_state = state if previous_changes.has_key?('state')

      if changed_state == 'closed'
        WebHook.execute(:merge_request_hooks, self, action: 'close')
      elsif changed_state == 'merged'
        WebHook.execute(:merge_request_hooks, self, action: 'merge')
      elsif changed_state == 'opened' && previous_changes['state'].first == 'closed'
        PullRequestWorker2.perform_async(:push, id, pusher_id: updated_by_id, branch_type: 'reopen')
        NotificationWorker.perform_async(:pull_request, action: :reopen, actor: updated_by_id, target_id: id)
      end
    elsif transaction_include_any_action?([ :destroy ])
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    end

    if previous_changes.has_key?('state')
      keys = []
      keys << CacheKey.pull_requests_active_count(repo_id)
      keys << "#{Ticket::COUNT_GROUP_TICKETS}#{repo.namespace_id}"

      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?

      Rails.cache.delete_multi(Array(keys))
    end
  end

  def pr_attributes_change
    pr_relate_ticket_sync if body_changed?
    create_operation_log("#{state}_pr") if state_changed? && %w[merged closed].include?(state)
    create_operation_log('milestone') if milestone_id_changed?
    pr_create_priority_operation_log if priority_changed?
  end

  def pr_relate_ticket_sync
    current_user = updated_by
    old_body_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(pull_request_info&.body || '')
    ticket_idents = Gitskiff::TicketExtractor.new.pr_relate_ticket(body)

    if in_team?
      ent = team
      tickets = if current_user.in_the_team?(ent)
                 ent.tickets.where(ident: ticket_idents.uniq)
                else
                 ent.tickets.with_public.where(tickets: { ident: ticket_idents.uniq })
                end
    else
      tickets = repo.tickets.where(ident: ticket_idents.uniq)
    end

    new_ticket_id = tickets.pluck(:id)
    old_ticket_id = related_tickets.where(ident: old_body_idents).pluck(:id)
    add_relate = new_ticket_id - old_ticket_id
    remove_relate = old_ticket_id - new_ticket_id

    self.stale_related_ticket_ids = related_ticket_tasks.pluck(:targetable_id)
    add_relate.each { |ticket_id| add_relate_ticket_by_id(ticket_id) } if add_relate.present?
    if remove_relate.present?
      related_ticket_tasks.where(targetable_id: remove_relate).each { |task| task.destroy(current_user) }
    end
    if add_relate.present? && !transaction_include_any_action?([ :create ])
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_link_ticket')
    end
  end

  def pr_create_priority_operation_log
    log = {
      user_id: updated_by_id,
      before_change_value: priority_was,
      after_change_value: priority
    }
    state_type_name = OperateLog::NOT_SET.include?(log[:before_change_value]) ? :setting_priority : :change_priority
    log[:state_type] = TicketOperateLog::STATE_TYPE[state_type_name]
    operate_logs.create(log)
  end

  def pr_update_infos
    pr_info = PullRequestInfo.find_or_create_by(pull_request_id: id)
    infos = {}
    infos[:body] = body if body != pr_info.body
    pr_info.update!(infos) unless infos.blank?
    self.pull_request_info = pr_info
  end

  def pr_update_label_ids
    new_label_ids = label_ids.map(&:to_i).uniq
    old_label_ids = label_pull_request_refs.pluck(:label_id)

    insert_label_ids = new_label_ids - old_label_ids
    delete_label_ids = old_label_ids - new_label_ids

    LabelPullRequestRef.transaction do
      if delete_label_ids.present?
        label_pull_request_refs.where(label_id: delete_label_ids).each do |ref|
          ref.updated_by = updated_by
          ref.destroy
        end
      end

      if insert_label_ids.present?
        label_belong = in_team? ? team : repo
        insert_label_ids = insert_label_ids & label_belong.labels.pluck(:id)
        insert_label_ids.each { |lid| label_pull_request_refs.create(updated_by:, label_id: lid) }
      end
    end

    if persisted? && opened? && (delete_label_ids.present? || insert_label_ids.present?)
      self.stale_label_ids = old_label_ids
      WebHook.execute(:merge_request_hooks, self, action: 'update', action_desc: 'update_label')
    end
  end

  def pr_update_label_names
    LabelPullRequestRef.transaction do
      new_label_names = label_names.map(&:to_s).uniq - [ '' ]
      old_label_names = labels.collect(&:name)

      add_label_names = new_label_names - old_label_names
      destroy_label_names = old_label_names - new_label_names

      if destroy_label_names.present?
        label_pull_request_refs.joins(:label).where(labels: { name: destroy_label_names }).readonly(false).each do |ref|
          ref.updated_by = updated_by
          ref.destroy
        end
      end

      if add_label_names.present?
        label_belong = in_team? ? team : repo
        add_label_names.each do |label_name|
          lbl = label_belong.labels.find_or_create_by(name: label_name)
          label_pull_request_refs.create(updated_by:, label_id: lbl.id)
        end
      end
    end
  end

  def pr_sync_update_assign
    new_assign_states = {}
    new_assign_states.merge!(check_state: current_check_state) if pr_assign_num_changed? || review_score_changed?
    new_assign_states.merge!(test_state: current_test_state) if pr_test_num_changed?
    new_assign_states.merge!(api_review_state: current_api_review_state) if pr_api_review_num_changed?
    update_columns(new_assign_states) unless new_assign_states.empty?
  rescue StandardError => e
    Gitskiff::AppLogger.error "Sync update assign error[#{id}]: #{e.message}"
  end

  def self.pr_create_note_for_ticket_closed_failed(pull_request, ticket_notes = [])
    return if ticket_notes.blank?
    begin
      note = "#{('Ticket: %{ticket_notes_join} failed to close PR due to self or descendant ticket\'\'s related ticket dependency constraint' % { ticket_notes_join: ticket_notes.join(', ') })}"
      params = { note: { note:, noteable_id: pull_request.id, noteable_type: 'PullRequest', repo_id: pull_request.repo_id } }
      user = pull_request.author
      Notes::CreateContext.new(nil, user, params).execute
    rescue Exception => e
      Gitskiff::AppLogger.info "#{__method__} error: #{e.message}"
    end
  end
end
