module PrReviewable
  extend ActiveSupport::Concern

  def reset_reviewer_results
    pr_reviewers.update_all(result: 'pending')
  end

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
    !!pr_reviewers.find_by(user_id: user.id, role: PrReviewer::REVIEWER)
  end

  def pending_reviewer?(user = nil)
    return false if user.blank?
    !!pr_reviewers.find_by(user_id: user.id, role: PrReviewer::REVIEWER, result: 'pending')
  end

  def add_reviewer(user_id, is_code_owner: false, notify: true)
    return if user_id.blank? || user_id == 0
    pr_reviewer = pr_reviewers.find_by(user_id:, role: PrReviewer::REVIEWER)
    return pr_reviewer if pr_reviewer.present?
    user = User.find_by(id: user_id)
    return self.errors.add(:base, 'No such user') unless user.present?
    return self.errors.add(:base, ('User %{name} is not in the repository' % { name: user.username })) unless repo.can_assignee_user_ids.include?(user.id) || user.can?(:setting, self.repo)

    pr_reviewer = pr_reviewers.create(user_id:, role: PrReviewer::REVIEWER)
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

  def reset_reviewer_result(user)
    pr_reviewer = pr_reviewers.find_by(user_id: user.id, role: PrReviewer::REVIEWER)
    return if pr_reviewer.result == 'pending'
    pr_reviewer.update(user_id: user.id, result: 'pending')
    refresh_check_state!
    OperateLogs::Writers.record(
      self,
      user: updated_by, action: OperateLogs::ActionCode::PR_RESET_REVIEWER_RESULT,
      after_change_id: user&.id, reviewer_name: user&.name
    )
  end

  def sync_reviewers(user_ids, force_remove_code_owner: false)
    user_ids      = Array(user_ids).map(&:to_i)
    old_reviewers = pr_reviewers.reviewers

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
    delete_reviewers = pr_reviewers.includes(:code_owner_duty).reviewers.where(user_id: user_ids)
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

  def review_poll_passed?
    # Pull requests add reviewers after the parent row is saved. That save can
    # cache an empty association on this same instance, so query the persisted
    # reviewer rows directly when deciding whether the gate has passed.
    all_reviewers = assigned_reviewers

    # GitHub semantics: any standing "request changes" blocks the merge no
    # matter how many approvals exist. Only the reviewer changing their vote
    # or an admin dismissing the review lifts the block.
    return false if all_reviewers.any?(&:rejected?)

    code_owners = all_reviewers.select { |r| r.code_owner? }

    code_owner_passed = check_code_owner_poll?(code_owners)
    # A branch policy's required count does not shrink when fewer reviewers
    # happen to be assigned. In particular, an empty reviewer list must not
    # make a PR with a required approval look approved during creation.
    reviewers_passed  = all_reviewers.count(&:approved?) >= required_review_num

    code_owner_passed && reviewers_passed
  end

  def blocking_reviewers
    pr_reviewers.reviewers.where(result: 'rejected')
  end

  # Single source of truth for who may submit a review (used by both the
  # Submit review button render guard and reviews#submit): assigned reviewers
  # only, never the PR author, and only while the PR is open.
  def can_review?(user)
    return false if user.blank? || !opened?
    return false if author_id == user.id

    pr_reviewers.reviewers.exists?(user_id: user.id)
  end

  def require_check?
    required_review_num > 0 || assigned_reviewers.any?(&:code_owner?)
  end

  # check_state is a cached projection of current_check_state (kept for list
  # filtering); refresh it whenever the policy may have changed.
  def refresh_check_state!
    fresh = current_check_state
    if self.class.check_states[check_state] != fresh
      update_columns(check_state: fresh)
      self.check_state = fresh
    end
    fresh
  end

  def check_code_owner_poll?(code_owners)
    code_owners.count(&:approved?) >= code_owners.count
  end

  def current_check_state
    all_reviewers = assigned_reviewers

    # A standing "request changes" always keeps the PR in the needs-review
    # state, regardless of approval counts or code-owner status.
    return PullRequest::NEED_STATE if all_reviewers.any?(&:rejected?)

    code_owners    = all_reviewers.select(&:code_owner?)
    code_owner_passed = check_code_owner_poll?(code_owners)
    reviewers_passed  = all_reviewers.count(&:approved?) >= required_review_num
    review_pass       = code_owner_passed && reviewers_passed
    has_code_owner = !code_owners.empty?
    required       = required_review_num

    pass_state = -> {
      (required > 0 && review_pass) || (required.zero? && code_owner_passed)
    }

    no_need_state = -> {
      required.zero? && review_pass && !has_code_owner
    }

    return PullRequest::NO_NEED_STATE if no_need_state.call
    return PullRequest::PASS_STATE if pass_state.call
    PullRequest::NEED_STATE
  end

  private

  def assigned_reviewers
    PrReviewer.where(pull_request_id: id, role: PrReviewer::REVIEWER).includes(:code_owner_duty).to_a
  end
end
