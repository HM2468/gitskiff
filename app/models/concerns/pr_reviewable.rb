module PrReviewable
  extend ActiveSupport::Concern

  def check_state_validate
    return unless check_state_changed?
    int_val = self.class.check_states[check_state]
    unless [ PullRequest::NO_NEED_STATE, PullRequest::NEED_STATE, PullRequest::PASS_STATE ].include?(int_val)
      errors.add('This status does not exist', '')
    end
  end

  def already_check?
    int_val = self.class.check_states[check_state]
    [ PullRequest::NO_NEED_STATE, PullRequest::PASS_STATE ].include?(int_val)
  end

  def need_check?
    self.class.check_states[check_state] == PullRequest::NEED_STATE
  end

  def reviewer?(user = nil)
    return false if user.blank?
    pr_reviewers.exists?(user_id: user.id)
  end

  def add_reviewer(user_id, is_code_owner: false, notify: true)
    return if user_id.blank? || user_id == 0
    pr_reviewer = pr_reviewers.find_by(user_id:)
    return pr_reviewer if pr_reviewer.present?
    user = User.find_by(id: user_id)
    return self.errors.add(:base, 'No such user') unless user.present?
    return self.errors.add(:base, ('User %{name} is not in the repository' % { name: user.username })) unless repo.can_assignee_user_ids.include?(user.id) || user.can?(:setting, self.repo)

    pr_reviewer = pr_reviewers.create(user_id:)
    refresh_check_state!
    if notify
      EventBus.publish('pull_request.review_requested', actor: User.find_by(id: updated_by_id), subject: self, team:, metadata: { target_user_id: user_id })
    end

    unless is_code_owner
      OperateLogs::Writers.record(
        self,
        user: updated_by, action: OperateLogs::ActionCode::PR_SET_REVIEWER,
        after_change_id: user.id, reviewer_name: user.name
      )
    end
    pr_reviewer
  end

  def sync_reviewers(user_ids, force_remove_code_owner: false)
    user_ids      = Array(user_ids).map(&:to_i)
    old_reviewers = pr_reviewers.to_a

    delete_user_ids   = []
    real_old_user_ids = []
    old_reviewers.map do |reviewer|
      if user_ids.include?(reviewer.user_id) || self.code_owner_user_ids.include?(reviewer.user_id)
        real_old_user_ids << reviewer.user_id
      else
        delete_user_ids << reviewer.user_id
      end
    end

    remove_reviewers(delete_user_ids, force_remove_code_owner:) if delete_user_ids.present?
    (user_ids - real_old_user_ids).each { |uid| add_reviewer(uid) }
  end

  # @raise PrReviewer::ForbiddenCancelCodeOwnerReviewer
  def remove_reviewers(user_ids, force_remove_code_owner: false)
    user_ids         = Array(user_ids).map(&:to_i)
    delete_reviewers = pr_reviewers.includes(:code_owner_duty).where(user_id: user_ids)
    delete_user_ids  = delete_reviewers.map do |reviewer|
      raise PrReviewer::ForbiddenCancelCodeOwnerReviewer if reviewer.code_owner_duty.present? && !force_remove_code_owner
      reviewer.user_id
    end
    delete_reviewers.destroy_all

    actor = updated_by
    rows  = User.where(id: delete_user_ids).map do |u|
      {
        target_id:         self.id,
        target_type:       'PullRequest',
        user_id:           actor&.id,
        state_type:        OperateLogs::ActionCode::PR_UNSET_REVIEWER,
        after_change_id:   u.id,
        metadata:          { 'reviewer_name' => u.name },
        created_at:        Time.current,
        updated_at:        Time.current
      }
    end
    OperateLogs::Writers.bulk_write(rows)
  end

  # The branch protection policy is the single source of truth for how many
  # approvals a PR needs — nothing is stored on the PR itself.
  def required_review_num
    current_protection_policy&.required_approval_count.to_i
  end

  # ---------------------------------------------------------------------------
  # Review verdicts — computed, never stored
  # ---------------------------------------------------------------------------
  #
  # A reviewer's verdict is their latest approved / changes_requested /
  # dismissed PrReview; commented reviews are remarks and never count, and a
  # dismissed latest row means "not reviewed". Only assigned reviewers count.
  # With the repo's outdate_pr_rereview toggle on, a review counts only for
  # the head it was given against (head_sha: the commit to compare, by
  # default the one a merge takes, diff_refs.head_sha).

  # { reviewer user_id => latest verdict PrReview }, one query
  def latest_verdict_reviews
    reviewer_ids = PrReviewer.where(pull_request_id: id).select(:user_id)
    PrReview.where(pull_request_id: id, author_id: reviewer_ids, state: PrReview::VERDICT_STATES)
            .select('DISTINCT ON (author_id) *').order(:author_id, id: :desc)
            .index_by(&:author_id)
  end

  # { reviewer user_id => 'approved' | 'changes_requested' }; reviewers without
  # a counting verdict are absent
  def review_verdicts(head_sha: nil, latest: latest_verdict_reviews)
    head = (head_sha || diff_refs&.head_sha) if repo.outdate_pr_rereview?
    latest.each_with_object({}) do |(user_id, review), verdicts|
      next if review.state_dismissed?
      next if head && review.review_head_sha != head

      verdicts[user_id] = review.state
    end
  end

  def review_poll_passed?(head_sha: nil)
    gate = review_gate(head_sha:)
    !gate[:blocked] && gate[:code_owner_passed] && gate[:reviewers_passed]
  end

  # Assigned reviewers whose verdict is "request changes"
  def blocking_reviewers(verdicts = review_verdicts)
    pr_reviewers.where(user_id: verdicts.select { |_, state| state == 'changes_requested' }.keys)
  end

  # Single source of truth for who may submit a review (used by both the
  # Submit review button render guard and reviews#submit): assigned reviewers
  # only, never the PR author, and only while the PR is open.
  def can_review?(user)
    return false if user.blank? || !opened?
    return false if author_id == user.id

    pr_reviewers.exists?(user_id: user.id)
  end

  def require_check?
    required_review_num > 0 || assigned_reviewers.any?(&:code_owner?)
  end

  # check_state is a cached projection of current_check_state (kept for list
  # filtering); refresh it whenever the verdicts or the policy may have changed.
  def refresh_check_state!(head_sha: nil)
    fresh = current_check_state(head_sha:)
    if self.class.check_states[check_state] != fresh
      update_columns(check_state: fresh)
      self.check_state = fresh
    end
    fresh
  end

  # refresh_check_state!, except that falling out of the approved state goes
  # through re_check!, which announces pull_request.recheck_requested.
  def sync_check_state!(head_sha: nil)
    fresh = current_check_state(head_sha:)
    if check_state_check_approved? && fresh == PullRequest::NEED_STATE
      re_check!
      fresh
    else
      refresh_check_state!(head_sha:)
    end
  end

  def code_owners_approved?(verdicts = review_verdicts)
    check_code_owner_poll?(assigned_reviewers.select(&:code_owner?), verdicts)
  end

  def check_code_owner_poll?(code_owners, verdicts)
    code_owners.all? { |reviewer| verdicts[reviewer.user_id] == 'approved' }
  end

  def current_check_state(head_sha: nil)
    gate = review_gate(head_sha:)
    # A standing "request changes" always keeps the PR in the needs-review
    # state, regardless of approval counts or code-owner status.
    return PullRequest::NEED_STATE if gate[:blocked]

    required = required_review_num
    review_pass = gate[:code_owner_passed] && gate[:reviewers_passed]
    return PullRequest::NO_NEED_STATE if required.zero? && review_pass && !gate[:has_code_owner]
    return PullRequest::PASS_STATE if (required > 0 && review_pass) || (required.zero? && gate[:code_owner_passed])

    PullRequest::NEED_STATE
  end

  private

  def review_gate(head_sha: nil)
    reviewers = assigned_reviewers
    verdicts  = review_verdicts(head_sha:)
    code_owners = reviewers.select(&:code_owner?)
    {
      # GitHub semantics: any standing "request changes" blocks the merge no
      # matter how many approvals exist
      blocked:           verdicts.value?('changes_requested'),
      has_code_owner:    code_owners.any?,
      code_owner_passed: check_code_owner_poll?(code_owners, verdicts),
      # A branch policy's required count does not shrink when fewer reviewers
      # happen to be assigned: an empty reviewer list must not make a PR with
      # a required approval look approved during creation.
      reviewers_passed:  verdicts.count { |_, state| state == 'approved' } >= required_review_num
    }
  end

  # Pull requests add reviewers after the parent row is saved. That save can
  # cache an empty association on this same instance, so query the persisted
  # reviewer rows directly.
  def assigned_reviewers
    PrReviewer.where(pull_request_id: id).includes(:code_owner_duty).to_a
  end
end
