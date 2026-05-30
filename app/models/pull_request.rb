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
  include AASM
  include PullRequestMerge
  include PullRequestDiffs
  include PullRequestLabels
  include PullRequestTickets
  include PullRequestCallbacks

  # ---------------------------------------------------------------------------
  # Constants
  # ---------------------------------------------------------------------------

  NO_SET        = 0
  NO_NEED_STATE = 0
  NEED_STATE    = 1
  PASS_STATE    = 2
  API_MERGE     = 'api_merge'.freeze
  WEB_MERGE     = 'web_merge'.freeze
  COMMIT_MERGE  = 'commit_merge'.freeze
  FILTER_STATE  = %w[all opened merged closed].freeze

  STATE_INT = {
    opened:   40,
    reopened: 30,
    merged:   20,
    closed:   10
  }.with_indifferent_access

  # ---------------------------------------------------------------------------
  # Bitfields
  # ---------------------------------------------------------------------------

  bitfield :bits,       2 ** 0 => :squash_merge_choose
  bitfield :cache_bits, 2 ** 0 => :ref_pull_requests_exists

  MULTIPLE = {
    default_none_reviewer:     0x1,
    default_none_tester:       0x2,
    default_none_api_reviewer: 0x4
  }.freeze

  MULTIPLE.each do |key, value|
    define_method "#{key}?" do
      multiple & value == value
    end

    define_method "#{key}=" do |bool|
      self.multiple = multiple ^ value if send("#{key}?") != !!bool
    end
  end

  # ---------------------------------------------------------------------------
  # Virtual attributes
  # ---------------------------------------------------------------------------

  max_paginates_per 300

  attr_accessor :body, :label_ids, :label_names, :skip_labels
  attr_accessor :can_be_created, :merge_by_things, :cared_tickets,
                :stale_label_ids, :stale_related_ticket_ids
  attr_accessor :merge_type, :is_appoint_review, :is_appoint_test

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------

  belongs_to :source, foreign_key: 'source_repo', class_name: 'Repo'

  alias_method    :target_repo, :repo
  alias_method    :source_repo, :source
  alias_attribute :notes_count, :noteable_count

  belongs_to :assigned_user, foreign_key: 'assignee_id', class_name: 'User'
  belongs_to :test_user,     foreign_key: 'tester_id',   class_name: 'User'

  has_many :api_reviewers, -> { where(pull_request_assigns: { assign_type: 'api_review' }) }, through: :assigns, source: :user
  has_many :assign_users,  -> { where(pull_request_assigns: { assign_type: 'assign' }) },     through: :assigns, source: :user
  has_many :test_users,    -> { where(pull_request_assigns: { assign_type: 'test' }) },       through: :assigns, source: :user

  has_many :task_assignments,     as: :targetable, dependent: :delete_all
  has_many :related_ticket_tasks,
           -> { where(targetable_type: 'Ticket', task_type: 'relatedticket') },
           as: :assignmentable, class_name: 'TaskAssignment'
  has_many :related_tickets, through: :related_ticket_tasks, source: :targetable, source_type: 'Ticket'

  has_many :notes,            class_name: 'Note', as: :noteable
  has_many :root_diff_notes,  -> { where(ancestry: nil).where.not(diff_position_id: nil) }, class_name: 'Note', as: :noteable
  has_many :diff_positions,   dependent: :destroy, inverse_of: :pull_request
  has_many :operate_logs,     as: :target, dependent: :delete_all
  has_many :pass_review_logs, -> { pass_review.order(:id) }, as: :target, class_name: 'OperateLog'

  has_many :label_pull_request_refs, class_name: 'LabelPullRequestRef',
           foreign_key: 'pull_request_id', dependent: :delete_all
  has_many :labels, through: :label_pull_request_refs, class_name: 'Label', source: :label

  has_many :pull_request_reviews, dependent: :destroy
  has_many :conversations,        foreign_key: 'pull_request_id', dependent: :destroy, class_name: 'PullRequestConversation'
  has_many :pull_request_blocks,  dependent: :destroy
  has_many :ref_pull_requests,    through: :pull_request_blocks, class_name: 'PullRequest',
           foreign_key: 'ref_pull_request_id', dependent: :destroy

  has_one :merged_log,             -> { merged_pr }, as: :target, class_name: 'OperateLog'
  has_one :pull_request_info,      dependent: :destroy, inverse_of: :pull_request
  has_one :lite_pull_request_info,
          -> { select(PullRequestInfo.column_names - %w[st_commits st_diffs]) },
          class_name: 'PullRequestInfo'

  delegate :st_commits, :commits_count, :diffs_real_size, :diffs_overflow?,
           :viewed_file?, :update_viewed_file,
           to: :pull_request_info, allow_nil: true

  # ---------------------------------------------------------------------------
  # State machines
  # ---------------------------------------------------------------------------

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

    event :re_check, after: -> { Notification::DispatchJob.perform_later(:pull_request, action: :assign, actor: author_id, target_id: id) } do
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

    event :re_test, after: -> { Notification::DispatchJob.perform_later(:pull_request, action: :test, actor: author_id, target_id: id) } do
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

    event :re_api_review, after: -> { Notification::DispatchJob.perform_later(:pull_request, action: :api_review, actor: author_id, target_id: id) } do
      transitions from: :api_review_approved, to: :api_review_pending
    end
  end

  # ---------------------------------------------------------------------------
  # Validations
  # ---------------------------------------------------------------------------

  validates :source_repo,   presence: true
  validates :source_branch, presence: true
  validates :target_branch, presence: true
  validate  :pr_feature_enabled,  on: :create
  validate  :no_duplicate_pr
  validate  :milestone_exists
  validate  :assignee_id_validate
  validate  :tester_id_validate
  validate  :check_state_validate
  validate  :test_state_validate
  validate  :api_review_state_validate

  # ---------------------------------------------------------------------------
  # Scopes
  # ---------------------------------------------------------------------------

  scope :opened,       -> { where(state_int: STATE_INT[:opened]) }
  scope :reopened,     -> { where(state_int: STATE_INT[:reopened]) }
  scope :merged,       -> { where(state_int: STATE_INT[:merged]) }
  scope :closed,       -> { where(state_int: STATE_INT[:closed]) }
  scope :active,       -> { where(state_int: [ STATE_INT[:opened], STATE_INT[:reopened] ]) }
  scope :authored,     ->(user) { where(author_id: user) }
  scope :by_branch,    ->(branch) { where('source_branch LIKE :b OR target_branch LIKE :b', b: branch) }
  scope :by_milestone, ->(milestone) { where(milestone_id: milestone) }
  scope :with_states,  ->(*states) { where(state: states.flatten.map(&:to_s)) }
  scope :belongs_team, ->(team) { where(pull_requests: { team_id: team.id }) }
  scope :not_in_team,  -> { where(pull_requests: { team_id: 0 }) }

  scope :assigned,      ->(user) { joins(:assigns).where("assign_type = 'assign' AND user_id = ?", user.id) }
  scope :tested,        ->(user) { joins(:assigns).where("assign_type = 'test' AND user_id = ?", user.id) }
  scope :cared,         ->(user) { joins(:assigns).where(pull_request_assigns: { user_id: user&.id }).distinct }
  scope :assigned_or_test, ->(uid) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type IN (?)', uid, [ 'assign', 'test' ]) }
  scope :assigned_to,      ->(uid, type) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type = ?', uid, type) }
  scope :related_to_me,    ->(uid) { joins(:assigns).where('pull_request_assigns.user_id = ? AND pull_request_assigns.assign_type IN (?)', uid, [ 'create', 'assign', 'test' ]).uniq }
  scope :by_milestone,     ->(milestone) { where(milestone_id: milestone) }

  scope :with_merge_status,     ->(*s) { where(merge_status: s.flatten.map(&:to_s)) }
  scope :with_check_state,      ->(*s) { where(check_state:      s.flatten.map { |v| check_states[v.to_s] }) }
  scope :with_test_state,       ->(*s) { where(test_state:       s.flatten.map { |v| test_states[v.to_s] }) }
  scope :with_api_review_state, ->(*s) { where(api_review_state: s.flatten.map { |v| api_review_states[v.to_s] }) }

  scope :with_public, -> {
    joins('INNER JOIN repos as proj ON proj.id = "pull_requests".repo_id')
      .where('proj.visibility = ?', 'public')
  }
  scope :not_internal_repo, -> {
    joins('INNER JOIN repos ON repos.id = "pull_requests".repo_id')
      .where('"pull_requests".team_id = ? OR repos.visibility = ?', 0, 'public')
  }
  scope :belongs_public_or_internal, -> {
    joins(:repo).where("\"repos\".visibility IN ('public', 'internal') AND repos.parent_id > -1")
  }

  scope :filter_assigns, ->(pull_requests, assignee: nil, tester: nil, api_reviewer: nil) do
    next unless assignee.present? || tester.present? || api_reviewer.present?

    all_ids = pull_requests.pluck(:id)
    result  = nil
    intersect = ->(ids) { result = result ? result & ids : ids }

    if assignee.present?
      opts = { assign_type: 'assign' }
      opts[:user_id] = assignee if assignee.to_i != 0
      ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      intersect.call(assignee.to_i == 0 ? all_ids - ids : ids)
    end

    if tester.present?
      opts = { assign_type: 'test' }
      opts[:user_id] = tester if tester.to_i != 0
      ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      intersect.call(tester.to_i == 0 ? all_ids - ids : ids)
    end

    if api_reviewer.present?
      opts = { assign_type: 'api_review' }
      opts[:user_id] = api_reviewer if api_reviewer.to_i != 0
      ids = pull_requests.joins(:assigns).where(pull_request_assigns: opts).pluck(:id)
      intersect.call(api_reviewer.to_i == 0 ? all_ids - ids : ids)
    end

    where(id: result || [])
  end

  # ---------------------------------------------------------------------------
  # Class methods
  # ---------------------------------------------------------------------------

  class << self
    def find_by_id(id)
      find_by(id: id.to_i)
    rescue RangeError => ex
      Gitskiff::AppLogger.error("#{name}##{__method__}; #{ex.class}: #{ex.message}")
      nil
    end

    def find_by_repo_id(repo_id, id)
      pr = find_by_id(id)
      pr&.repo_id == repo_id ? pr : nil
    end

    def find_by_repo_id!(repo_id, id)
      find_by_repo_id(repo_id, id) || raise(ActiveRecord::RecordNotFound)
    end

    def find_by_repo_iid(repo_id, iid)
      find_by(repo_id: repo_id.to_i, iid: iid.to_i)
    rescue RangeError => ex
      Gitskiff::AppLogger.error("#{name}##{__method__}; #{ex.class}: #{ex.message}")
      nil
    end

    def find_by_repo_iid!(repo_id, iid)
      find_by_repo_iid(repo_id, iid) || raise(ActiveRecord::RecordNotFound)
    end

    def tagged_with_labels(labels)
      joins('INNER JOIN "label_pull_request_refs" ON "label_pull_request_refs"."pull_request_id" = "pull_requests"."id"
             INNER JOIN "labels" ON "labels"."id" = "label_pull_request_refs"."label_id"')
        .where(labels: { name: labels })
    end

    def tagged_with_label_ids(ids)
      ids = ids.is_a?(Array) ? ids : ids.split(',')
      joins(:label_pull_request_refs).where(label_pull_request_refs: { label_id: ids.take(20) })
    end

    def close_with_branch_and_repo_id(branch, repo_id, user)
      prs  = PullRequest.where(state: 'opened', repo_id:, target_branch: branch)
      prs |= PullRequest.where(state: 'opened', source_repo: repo_id, source_branch: branch)
      prs.each { |pr| pr.update(updated_by_id: user.try(:id), state_event: 'close') }
    end

    def pr_ids_set_cache_key(repo_id, assign_type, is_group = nil, group_id = nil)
      is_group ? "group_#{group_id}_#{assign_type}_pr_ids_set_key" : "repo_#{repo_id}_#{assign_type}_pr_ids_set_key"
    end

    def expire_pr_ids_set_cache(repo_ids, assign_type, is_group = nil, group_id = nil)
      keys = Array(repo_ids).map { |id| pr_ids_set_cache_key(id, assign_type, is_group, group_id) }
      Rails.cache.delete_multi(keys) if keys.present?
    end

    def pr_ids_set_with_cache(repo_id, assign_type, is_group = nil, group_id = nil)
      Rails.cache.fetch(pr_ids_set_cache_key(repo_id, assign_type, is_group, group_id), expires_in: 1.day) do
        PullRequestAssign.where(repo_id:, assign_type:).uniq.pluck(:user_id)
      end
    end

    def users_with_cache(repo_id, assign_type, is_group = nil, group_id = nil)
      user_ids = pr_ids_set_with_cache(repo_id, assign_type, is_group, group_id)
      User.where(id: user_ids)
    rescue
      expire_pr_ids_set_cache(Array(repo_id), assign_type, is_group, group_id)
      User.where(id: user_ids)
    end

    def create_note_for_failed_ticket_close(pull_request, ticket_notes = [])
      return if ticket_notes.blank?

      note_text = "Ticket(s) #{ticket_notes.join(', ')} could not be auto-closed: a related-ticket dependency prevents auto-close on merge."
      params = { note: { note: note_text, noteable_id: pull_request.id, noteable_type: 'PullRequest', repo_id: pull_request.repo_id } }
      Notes::CreateContext.new(nil, pull_request.author, params).call
    rescue => e
      Gitskiff::AppLogger.info "#{name}##{__method__} error: #{e.message}"
    end
  end

  # ---------------------------------------------------------------------------
  # Instance methods — identity / state
  # ---------------------------------------------------------------------------

  def saved?
    id && persisted?
  end

  # Override AASM-generated opened? to also treat reopened as opened
  def opened?
    state == 'opened' || state == 'reopened'
  end

  def in_team?
    repo.in_team?
  end

  def team_id
    repo.team_id
  end

  def team
    repo.team
  end

  def num_strategy?
    review_strategy == ::PrReviewRule::NUM
  end

  def score_strategy?
    review_strategy == ::PrReviewRule::SCORE
  end

  def need_some_review?
    need_check? || need_test? || need_api_review?
  end

  def review?
    pull_request_reviews.reviewed.exists?
  end

  def tester
    User.find_by_id tester_id
  end

  # ---------------------------------------------------------------------------
  # Instance methods — git refs
  # ---------------------------------------------------------------------------

  def pull_head
    "#{Gitskiff::Git::PULL_REF_PREFIX}#{iid}/head"
  end

  def target_repo_branch
    @target_repo_branch ||= Gitskiff::Git::BRANCH_REF_PREFIX + target_branch
  end

  def head_sha
    pull_request_info&.head_commit_sha.presence || pull_head_sha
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

  def fetch_ref!
    target_repo.repository.fetch_source_branch!(source_repo.repository, source_branch, pull_head)
  rescue Gitskiff::Git::Repository::GitError => e
    Gitskiff::AppLogger.info "#{self.class.name}##{__method__}, #{id}, #{e.message}"
    if opened? && e.message.include?("couldn't find remote ref")
      update(state_event: 'close')
    else
      raise e
    end
  end

  def clone_url(type = 'http')
    method = type == 'http' ? :http_url_to_repo : :ssh_url_to_repo
    "git fetch #{repo.send(method)} pull/#{iid}/head:pr_#{iid}"
  end

  # ---------------------------------------------------------------------------
  # Instance methods — branch protection
  # ---------------------------------------------------------------------------

  def target_normal_branch?
    target_protected_branch.nil? || target_protected_branch.normal?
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

  def target_readonly_branch?
    target_protected_branch&.is_readonly?
  end

  def current_protection_rule
    target_protected_branch&.current_protection_rule
  end

  def source_protected_branch
    @source_protected_branch ||= source_repo.fetch_protected_branch_by_name(source_branch)
  end

  def target_protected_branch
    @target_protected_branch ||= repo.fetch_protected_branch_by_name(target_branch)
  end

  def target_branch_exists?
    target_repo.repository.expire_branches_cache
    target_repo.repository.branch_exists?(target_branch)
  end

  def source_branch_exists?
    source_repo.repository.expire_branches_cache
    source_repo.repository.branch_exists?(source_branch)
  end

  # ---------------------------------------------------------------------------
  # Instance methods — mergeability
  # ---------------------------------------------------------------------------

  def need_check_mergeability?
    unchecked? || resolving?
  end

  def check_mergeability(recheck: false)
    mark_as_mergeable if merged? && unchecked?
    return unless opened?
    return unless unchecked? || recheck

    Repos::PullRequests::MergeabilityCheckService.new(self).call
  end

  def check_runs
    return @check_runs if defined?(@check_runs)

    @check_runs = repo.check_runs.where(head_sha:).latest.to_a

    if current_protection_rule&.strict?
      (current_protection_rule.contexts || []).each do |check_name|
        if (check = @check_runs.find { |c| c.name == check_name })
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

  # ---------------------------------------------------------------------------
  # Instance methods — head commit
  # ---------------------------------------------------------------------------

  def head_commit
    return @head_commit if defined?(@head_commit)

    @head_commit = repo.repository.commit(pull_head)
    return @head_commit unless @head_commit.nil?

    fetch_ref! rescue nil
    @head_commit = repo.repository.commit(pull_head)
  end

  # ---------------------------------------------------------------------------
  # Instance methods — events
  # ---------------------------------------------------------------------------

  def merged_event
    repo.events.where(target_id: id, target_type: 'PullRequest', action: Event::MERGED).last
  end

  def closed_event
    repo.events.where(target_id: id, target_type: 'PullRequest', action: Event::CLOSED).last
  end

  # ---------------------------------------------------------------------------
  # Instance methods — reviews
  # ---------------------------------------------------------------------------

  def pull_request_reviews_with_cache
    PullRequestReview.review_with_caches(self)
  end

  def reviews_with_state(state, author_id: nil, review_id: nil, sort_by_id: nil)
    reviews = pull_request_reviews_with_cache
    reviews.select! do |r|
      r.state == state &&
        (author_id.blank? || r.author_id == author_id.to_i) &&
        (review_id.blank? || r.id == review_id.to_i)
    end

    if sort_by_id.present?
      if (self_review = reviews.find { |r| r.author_id == sort_by_id.to_i })
        reviews.delete(self_review)
        reviews.unshift(self_review)
      end
    end
    reviews
  end

  # ---------------------------------------------------------------------------
  # Instance methods — blocking PRs
  # ---------------------------------------------------------------------------

  def add_blocking_prs(ref_prs)
    ref_prs.each { |ref_pr| pull_request_blocks.find_or_initialize_by(ref_pull_request: ref_pr) }
  end

  def remove_blocking_prs(ref_prs = nil)
    return pull_request_blocks.destroy_all if ref_prs.blank?

    pull_request_blocks.where.not(ref_pull_request: ref_prs).destroy_all
  end

  # ---------------------------------------------------------------------------
  # Instance methods — async creation cache
  # ---------------------------------------------------------------------------

  def set_auto_create_key
    Rails.cache.write("auto_create_pr:prid:#{id}", 1, expires_in: 1.hour)
  end

  def delete_auto_create_key
    Rails.cache.delete("auto_create_pr:prid:#{id}")
  end

  def auto_create_pending?
    Rails.cache.exist?("auto_create_pr:prid:#{id}")
  end

  # Backward-compatible aliases
  alias_method :set_auto_pr_key,     :set_auto_create_key
  alias_method :del_auto_pr_key,     :delete_auto_create_key
  alias_method :exists_auto_pr_key?, :auto_create_pending?

  # ---------------------------------------------------------------------------
  # Instance methods — operation logs
  # ---------------------------------------------------------------------------

  def create_operation_log(type, log_message = nil)
    operated_by = nil
    comment     = nil
    state_type  = nil

    if %w[milestone assignee tester].include?(type)
      if send("#{type}_id").to_i > 0
        operated_by = send(type)
        comment     = type == 'milestone' ? operated_by.try(:title) : operated_by.try(:name)
        state_type  = OperateLog.const_get("SET_#{type.upcase}")
      elsif send("#{type}_id_was").to_i > 0
        state_type = OperateLog.const_get("UNSET_#{type.upcase}")
      end
    elsif [ OperateLog::PUSH, OperateLog::FORCE_PUSH,
            OperateLog::REOPENED_ACTION, OperateLog::CHANGE_TARGET_BRANCH_STR ].include?(type)
      resets = []
      resets << 'uncheck'     if PullRequest.check_states[check_state]         == PASS_STATE
      resets << 'untest'      if PullRequest.test_states[test_state]           == PASS_STATE
      resets << 'unapireview' if PullRequest.api_review_states[api_review_state] == PASS_STATE
      comment = resets.join('_')
    elsif type == OperateLog::MERGED_ACTION
      comment = merge_by_things
    end

    if %w[add_block_pr remove_block_pr check_pass check_over].include?(type)
      state_type ||= OperateLog.const_get(type.upcase)
      log = OperateLog.create_operation_log(self, updated_by_id, operated_by, comment, state_type)
      return log.update(after_change_value: log_message)
    end

    state_type ||= OperateLog.const_get(type.upcase)
    log = OperateLog.create_operation_log(self, updated_by_id, operated_by, comment, state_type)

    if type == 'update_body'
      return log.update(before_change_value: pull_request_info&.body || '', after_change_value: body)
    end

    changes_map = changes.presence || previous_changes.presence || {}
    return if changes_map.blank?

    changes_map.each do |key, value|
      next unless %w[title milestone_id].include?(key)
      attrs = {}
      case key
      when 'title'
        attrs[:before_change_value], attrs[:after_change_value] = value
      when 'milestone_id'
        attrs[:before_change_id], attrs[:after_change_id] = value
        attrs[:change_type] = 'Milestone'
        attrs[:before_change_value] = Milestone.find(attrs[:before_change_id]).title if OperateLog::NOT_SET.exclude?(attrs[:before_change_id])
        attrs[:after_change_value]  = Milestone.find(attrs[:after_change_id]).title  if OperateLog::NOT_SET.exclude?(attrs[:after_change_id])
      end
      log.update(attrs)
    end
  end

  # Find an open PR with identical source/target branch pair (used by base_service for duplicate check)
  def duplicate_pull
    PullRequest.find_by(
      state: :opened,
      repo_id:,
      target_branch:,
      source_repo:,
      source_branch:
    )
  end

  # ---------------------------------------------------------------------------
  # Private: validations
  # ---------------------------------------------------------------------------

  private

  def pr_feature_enabled
    errors.add(:base, 'Pull Requests are disabled for the target repository.') unless target_repo.pull_requests_enabled?
  end

  def no_duplicate_pr
    return unless new_record?

    errors.add(:base, 'An open Pull Request already exists for this branch pair.') if duplicate_pull
  end

  def milestone_exists
    self.milestone_id ||= NO_SET
    return unless milestone_id_changed?
    return if milestone_id == NO_SET

    errors.add(:milestone_id, 'does not exist') unless repo.milestones.exists?(id: milestone_id)
  end
end
