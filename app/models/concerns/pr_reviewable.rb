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

  def add_reviewer(user_id, is_code_owner: false)
    return if user_id.blank? || user_id == 0
    pr_reviewer = pr_reviewers.find_by(user_id:, role: PrReviewer::REVIEWER)
    return pr_reviewer if pr_reviewer.present?
    user = User.find_by(id: user_id)
    return self.errors.add(:base, 'No such user') unless user.present?
    return self.errors.add(:base, ('User %{name} is not in the repository' % { name: user.username })) unless repo.can_assignee_user_ids.include?(user.id) || user.can?(:setting, self.repo)

    pr_reviewer = pr_reviewers.create(user_id:, role: PrReviewer::REVIEWER)
    EventBus.publish('pull_request.review_requested', actor: User.find_by(id: updated_by_id), subject: self, team:, metadata: { target_user_id: user_id })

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
    self.update_column(:check_state, current_check_state)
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
    OperateLogs::Writers.bulk_write(rows.map { |r| OperateLog.new(r) })
  end

  def review_poll_passed?
    all_reviewers = pr_reviewers.reviewers.includes(:code_owner_duty).to_a
    code_owners   = all_reviewers.select { |r| r.code_owner? }

    code_owner_passed = check_code_owner_poll?(code_owners)
    reviewers_passed  = all_reviewers.count(&:approved?) >= [ all_reviewers.count, pr_review_num ].min

    code_owner_passed && reviewers_passed
  end

  def sync_update_review_num(force: true)
    reviewers_count = pr_reviewers.reviewers.count
    this_review_num = [ pr_review_num, reviewers_count ].min

    return if this_review_num == pr_review_num

    if force
      update_column(:pr_review_num, this_review_num)
    else
      update(pr_review_num: this_review_num)
    end
  rescue StandardError => e
    Gitskiff::AppLogger.error "Sync update review num error[#{id}]: #{e.message}"
  end

  def require_check?
    pr_review_num > 0 || code_owner_pr_reviewers.exists?
  end

  def check_code_owner_poll?(code_owners)
    code_owners.count(&:approved?) >= code_owners.count
  end

  def current_check_state
    review_pass    = review_poll_passed?
    code_owners    = self.code_owner_pr_reviewers.to_a
    has_code_owner = !code_owners.empty?

    pass_state = -> {
      (pr_review_num > 0 && review_pass) || (pr_review_num.zero? && check_code_owner_poll?(code_owners))
    }

    no_need_state = -> {
      pr_review_num.zero? && review_pass && !has_code_owner
    }

    return PullRequest::NO_NEED_STATE if no_need_state.call
    return PullRequest::PASS_STATE if pass_state.call
    PullRequest::NEED_STATE
  end
end
