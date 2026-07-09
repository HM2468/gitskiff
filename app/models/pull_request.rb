# encoding: utf-8

# == Schema Information
#
# Table name: pull_requests(Pull requests)
#
#  id               :integer          not null, primary key
#  bits             :integer          default(8), not null
#  category         :integer          default(0), not null
#  check_state      :integer
#  closed_at        :datetime
#  iid              :integer
#  merge_commit_sha :string
#  merge_status     :string
#  noteable_count   :integer          default(0)
#  pr_assign_num    :integer          default(0), not null
#  priority         :integer          default(0)
#  review_score     :integer          default(0), not null
#  review_strategy  :string           default("num"), not null
#  source_branch    :string(255)      not null
#  source_repo      :integer          not null
#  state            :string
#  state_int        :integer
#  target_branch    :string(255)      not null
#  title            :string
#  created_at       :datetime
#  updated_at       :datetime
#  assignee_id      :integer          default(0)
#  author_id        :integer
#  repo_id          :integer          not null
#  revert_id        :integer          default(0), not null
#  team_id          :integer          default(0), not null
#  updated_by_id    :integer
#
# Indexes
#
#  idx_pr_author_updated               (author_id,updated_at)
#  idx_pr_created                      (created_at)
#  idx_pr_repo_author                  (repo_id,author_id)
#  idx_pr_repo_category                (repo_id,category)
#  idx_pr_repo_created                 (repo_id,created_at)
#  idx_pr_repo_merge_commit_sha_state  (repo_id,merge_commit_sha,state_int)
#  idx_pr_repo_state_closed_at         (repo_id,state_int,closed_at)
#  idx_pr_repo_state_created           (repo_id,state_int,created_at)
#  idx_pr_repo_state_tgt_branch        (repo_id,state,target_branch)
#  idx_pr_repo_state_tgt_branch_id     (repo_id,state_int,target_branch,id)
#  idx_pr_repo_updated                 (repo_id,updated_at)
#  idx_pr_src_repo_src_branch          (source_repo,source_branch)
#  idx_pr_src_repo_state_src_branch    (source_repo,state,source_branch)
#  idx_pr_team_category                (team_id,category)
#  idx_pr_team_repo                    (team_id,repo_id)
#  idx_pr_team_src_branch              (team_id,source_branch)
#  idx_pr_team_state_created           (team_id,state_int,created_at)
#  idx_pr_team_state_repo              (team_id,state,repo_id)
#  idx_pr_team_tgt_branch              (team_id,target_branch)
#  uq_pr_repo_iid                      (repo_id,iid) UNIQUE
#

class PullRequest < ActiveRecord::Base
  include TicketAttributes
  include InternalId
  include Reaction::Reactionable
  include CodeOwnerReviewable
  include PrReviewAssignable
  include CommitLinkTicket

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

  bitfield :bits, 2 ** 0 => :squash_merge_choose,
                  2 ** 1 => :draft,
                  2 ** 2 => :prune_branch,
                  2 ** 3 => :close_related_ticket,
                  2 ** 4 => :ref_pr_exists,
                  2 ** 5 => :default_none_reviewer

  # ---------------------------------------------------------------------------
  # Virtual attributes
  # ---------------------------------------------------------------------------

  max_paginates_per 300

  attr_accessor :body, :label_ids, :label_names, :skip_labels
  attr_accessor :can_be_created, :merge_by_things, :cared_tickets,
                :stale_label_ids, :stale_related_ticket_ids
  attr_accessor :merge_type, :is_appoint_review

  # ---------------------------------------------------------------------------
  # Associations
  # ---------------------------------------------------------------------------

  belongs_to :source, foreign_key: 'source_repo', class_name: 'Repo'

  alias_method    :target_repo, :repo
  alias_method    :source_repo, :source
  alias_attribute :notes_count, :noteable_count

  belongs_to :assigned_user, foreign_key: 'assignee_id', class_name: 'User'

  has_many :assign_users, -> { where(pr_reviewers: { role: PrReviewer::REVIEWER }) }, through: :assigns, source: :user

  has_many :related_ticket_links,
           -> { where(source_type: 'PullRequest') },
           class_name: 'TicketLink', foreign_key: :ticket_id, dependent: :delete_all
  has_many :related_tickets,
           through: :related_ticket_links, class_name: 'Ticket', source: :target_ticket

  has_many :notes,            class_name: 'Note', as: :noteable
  has_many :root_diff_notes,  -> { where(ancestry: nil).where.not(diff_position_id: nil) }, class_name: 'Note', as: :noteable
  has_many :diff_positions,   dependent: :destroy, inverse_of: :pull_request
  has_many :operate_logs,     as: :target, dependent: :delete_all
  has_many :pass_review_logs, -> { pass_review.order(:id) }, as: :target, class_name: 'OperateLog'

  has_many :label_pull_request_refs, class_name: 'LabelPullRequestRef',
           foreign_key: 'pull_request_id', dependent: :delete_all
  has_many :labels, through: :label_pull_request_refs, class_name: 'Label', source: :label

  has_many :pr_reviews, dependent: :destroy
  has_many :conversations,        foreign_key: 'pull_request_id', dependent: :destroy, class_name: 'PrConversation'
  has_many :pr_blocks,  dependent: :destroy
  has_many :ref_pull_requests,    through: :pr_blocks, class_name: 'PullRequest',
           foreign_key: 'ref_pull_request_id', dependent: :destroy

  has_one :merged_log,             -> { merged_pr }, as: :target, class_name: 'OperateLog'
  has_one :pr_info,      dependent: :destroy, inverse_of: :pull_request
  has_one :lite_pr_info,
          -> { select(PrInfo.column_names - %w[st_commits st_diffs]) },
          class_name: 'PrInfo'

  delegate :st_commits, :commits_count, :diffs_real_size, :diffs_overflow?,
           :viewed_file?, :update_viewed_file,
           to: :pr_info, allow_nil: true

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

    event :re_check, after: -> { EventBus.publish('pull_request.recheck_requested', actor: author, subject: self, team:) } do
      transitions from: :check_approved, to: :check_pending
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
  validate  :assignee_id_validate
  validate  :check_state_validate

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
  scope :with_states,  ->(*states) { where(state: states.flatten.map(&:to_s)) }
  scope :belongs_team, ->(team) { where(pull_requests: { team_id: team.id }) }
  scope :not_in_team,  -> { where(pull_requests: { team_id: 0 }) }

  scope :assigned,      ->(user) { joins(:assigns).where(pr_reviewers: { role: PrReviewer::REVIEWER, user_id: user.id }) }
  scope :cared,         ->(user) { joins(:assigns).where(pr_reviewers: { user_id: user&.id }).distinct }
  scope :assigned_to,      ->(uid, type) { joins(:assigns).where('pr_reviewers.user_id = ? AND pr_reviewers.role = ?', uid, type) }
  scope :related_to_me,    ->(uid) { joins(:assigns).where('pr_reviewers.user_id = ? AND pr_reviewers.role IN (?)', uid, [ PrReviewer::CREATOR, PrReviewer::REVIEWER ]).uniq }

  scope :with_merge_status,     ->(*s) { where(merge_status: s.flatten.map(&:to_s)) }
  scope :with_check_state,      ->(*s) { where(check_state: s.flatten.map { |v| check_states[v.to_s] }) }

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

  scope :filter_assigns, ->(pull_requests, assignee: nil) do
    next unless assignee.present?

    all_ids = pull_requests.pluck(:id)
    opts    = { role: PrReviewer::REVIEWER }
    opts[:user_id] = assignee if assignee.to_i != 0
    ids = pull_requests.joins(:assigns).where(pr_reviewers: opts).pluck(:id)
    where(id: assignee.to_i == 0 ? all_ids - ids : ids)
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
        PrReviewer.where(repo_id:, role: assign_type).uniq.pluck(:user_id)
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
      Notes::CreateService.new(nil, pull_request.author, params).call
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

  def team_scoped?
    repo.team_scoped?
  end

  def team_id
    repo.team_id
  end

  def team
    repo.team
  end

  def num_strategy?
    review_strategy == "count"
  end

  def score_strategy?
    review_strategy == "score"
  end

  def need_some_review?
    need_check?
  end

  def review?
    pr_reviews.where(state: %w[commented approved changes_requested]).exists?
  end

  # ---------------------------------------------------------------------------
  # Instance methods — git refs
  # ---------------------------------------------------------------------------

  def pull_head
    "#{GitObject::PULL_REF_PREFIX}#{iid}/head"
  end

  def target_repo_branch
    @target_repo_branch ||= GitObject::BRANCH_REF_PREFIX + target_branch
  end

  def head_sha
    pr_info&.head_commit_sha.presence || pull_head_sha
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
  rescue GitObject::Repository::GitError => e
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
    target_branch_protection_state == "none"
  end

  def target_protected_can_merge?(current_user)
    current_protection_policy&.user_can_merge?(current_user)
  end

  def source_protected_branch?
    source_branch_protection_state == "protected"
  end

  def target_protected_branch?
    target_branch_protection_state == "protected"
  end

  def target_readonly_branch?
    target_branch_protection_state == "readonly"
  end

  def current_protection_policy
    @current_protection_policy ||= BranchProtectionPolicy.resolve_for(repo, target_branch)
  end

  def source_protected_branch
    @source_protected_branch ||= source_repo.fetch_protected_branch_by_name(source_branch)
  end

  def target_protected_branch
    @target_protected_branch ||= repo.fetch_protected_branch_by_name(target_branch)
  end

  def target_branch_protection_state
    @target_branch_protection_state ||= if target_protected_branch&.protection_source_manual?
                                          target_protected_branch.protection_state
                                        else
                                          BranchProtectionPolicy.protection_state_for(repo, target_branch)
                                        end
  end

  def source_branch_protection_state
    @source_branch_protection_state ||= if source_protected_branch&.protection_source_manual?
                                          source_protected_branch.protection_state
                                        else
                                          BranchProtectionPolicy.protection_state_for(source_repo, source_branch)
                                        end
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

    if current_protection_policy&.strict_status_checks? && current_protection_policy&.require_status_checks?
      (current_protection_policy.required_status_check_contexts || []).each do |check_name|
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

  def pr_reviews_with_cache
    PrReview.review_with_caches(self)
  end

  def reviews_with_state(state, author_id: nil, review_id: nil, sort_by_id: nil)
    reviews = pr_reviews_with_cache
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
    ref_prs.each { |ref_pr| pr_blocks.find_or_initialize_by(ref_pull_request: ref_pr) }
  end

  def remove_blocking_prs(ref_prs = nil)
    return pr_blocks.destroy_all if ref_prs.blank?

    pr_blocks.where.not(ref_pull_request: ref_prs).destroy_all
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

  def create_operation_log(type)
    reset_states = []
    reset_states << 'uncheck' if PullRequest.check_states[check_state] == PASS_STATE
    ac = OperateLogs::ActionCode

    case type
    when OperateLog::PUSH
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_PUSH_CODE, reset_states: reset_states)
    when OperateLog::FORCE_PUSH
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_FORCE_PUSH_CODE, reset_states: reset_states)
    when OperateLog::REOPENED_ACTION
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_REOPEN, reset_states: reset_states)
    when OperateLog::CHANGE_TARGET_BRANCH_STR
      chmap = changes.presence || previous_changes.presence || {}
      before_b, after_b = chmap['target_branch'] || [target_branch, target_branch]
      OperateLogs::Writers.record(
        self, user: updated_by, action: ac::PR_CHANGE_TARGET_BRANCH,
        before_branch: before_b, after_branch: after_b, reset_states: reset_states
      )
    when OperateLog::MERGED_ACTION
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_MERGE, merge_method: merge_by_things)
    when 'change_draft'
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_CHANGE_DRAFT)
    when 'cancel_draft'
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_CANCEL_DRAFT)
    when :force_check_pass, 'force_check_pass'
      OperateLogs::Writers.record(self, user: updated_by, action: ac::PR_FORCE_CHECK_PASS)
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

  def review_note_root_ids(current_user)
    if current_user.present?
      pr_reviews.where(
        'state != :draft_state OR ( author_id = :user_id AND state = :draft_state )',
        draft_state: PrReview.states[:draft],
        user_id: current_user.id
      ).pluck(:note_root_id)
    else
      pr_reviews.where(
        'state != :draft_state',
        draft_state: PrReview.states[:draft]
      ).pluck(:note_root_id)
    end
  end

  private

  def set_iid
    old_iid = iid if iid.is_a?(Integer)
    super
    return unless old_iid
    return if old_iid == iid

    errors.add(:base, 'An unexpected error occurred. Please try again later!')
  end

  def pr_feature_enabled
    errors.add(:base, 'Pull Requests are disabled for the target repository.') unless target_repo.pr_enabled?
  end

  def no_duplicate_pr
    return unless new_record?

    errors.add(:base, 'An open Pull Request already exists for this branch pair.') if duplicate_pull
  end
end
