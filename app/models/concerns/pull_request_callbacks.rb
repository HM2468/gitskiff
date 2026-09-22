# frozen_string_literal: true

module PullRequestCallbacks
  extend ActiveSupport::Concern

  included do
    before_save  :normalize_fields
    before_save  :sync_state_int
    after_create :record_creator_and_activity
    after_save   :process_labels_and_changes
    after_update :log_title_and_body_changes
    after_destroy :cleanup_after_destroy
    after_commit  :dispatch_post_commit_events
    after_commit  :update_repo_pr_statistic
  end

  private

  def normalize_fields
    self.title    &&= self[:title]&.strip_4bytes
    self.body     &&= body.strip_4bytes
    self.team_id  = repo.team_id
  end

  def sync_state_int
    self.state_int = PullRequest::STATE_INT[state] if state_changed?
  end

  def record_creator_and_activity
    pr_reviewers.find_or_create_by(role: PrReviewer::CREATOR, user_id: author_id)
    Events::Factory.create_activity(self, Event.determine_action(self))
  end

  def process_labels_and_changes
    unless skip_labels
      if label_ids.is_a?(Array)
        sync_label_ids
      elsif label_names.is_a?(Array)
        sync_label_names
      end
    end

    track_attribute_changes
    persist_pr_info
    sync_check_state
  end

  def log_title_and_body_changes
    if saved_change_to_title?
      OperateLogs::Writers.record(
        self, user: updated_by,
        action: OperateLogs::ActionCode::PR_CHANGE_TITLE,
        before_change_value: title_before_last_save, after_change_value: title
      )
    end
    if body_changed?
      OperateLogs::Writers.record(
        self, user: updated_by,
        action: OperateLogs::ActionCode::PR_CHANGE_BODY,
        before_change_value: pr_info&.body || '', after_change_value: body
      )
    end
  end

  def cleanup_after_destroy
    NotifyDelivery.joins(:notify_event).where(notify_events: { subject_type: 'PullRequest', subject_id: id }).delete_all
  end

  def dispatch_post_commit_events
    if transaction_include_any_action?([ :create ])
      PrInfo.find_or_create_by(pull_request_id: id)
      EventBus.publish('pull_request.created', actor: updated_by, subject: self, team:)
    elsif transaction_include_any_action?([ :update ])
      dispatch_state_change_events
    end

    if previous_changes.has_key?('state')
      keys = [
        CacheKey.pr_active_count(repo_id),
        "#{Ticket::COUNT_GROUP_TICKETS}#{repo.namespace_id}"
      ]
      Rails.cache.delete_multi(keys)
    end
  end

  def dispatch_state_change_events
    return unless previous_changes.has_key?('state')

    # closed/merged events are published in after_close/after_merge AASM callbacks (pull_request_merge.rb)
    if state == 'opened' && previous_changes['state'].first == 'closed'
      PullRequest::ManageJob.perform_later(:push, id, pusher_id: updated_by_id, branch_type: 'reopen')
      EventBus.publish('pull_request.reopened', actor: updated_by, subject: self, team:)
    end
  end

  def update_repo_pr_statistic
    return if destroyed_by_association.present?

    pstat = RepoPrStatistic.find_or_create_by!(repo_id:)

    if transaction_include_any_action?([ :create ])
      pstat.increment!(:"#{state}_pr_count") if %w[opened merged closed].include?(state)
    elsif transaction_include_any_action?([ :update ])
      previous_state, current_state = previous_changes['state']
      return if previous_state.blank? || current_state == previous_state

      pstat.increment!(:"#{current_state}_pr_count") if %w[opened merged closed].include?(current_state)
      pstat.decrement!(:"#{previous_state}_pr_count") if %w[opened merged closed].include?(previous_state) && pstat.send(:"#{previous_state}_pr_count").positive?
    elsif transaction_include_any_action?([ :destroy ])
      pstat.decrement!(:"#{state}_pr_count") if %w[opened merged closed].include?(state) && pstat.send(:"#{state}_pr_count").positive?
    end
  end

  def track_attribute_changes
    sync_related_tickets_from_body if body_changed?
    # Runs in after_save, where state_changed? is already cleared — the
    # saved_change_to_ variant is what actually reflects this save's diff.
    return unless saved_change_to_state?

    if %w[merged closed].include?(state)
      code = state == 'merged' ? OperateLogs::ActionCode::PR_MERGE : OperateLogs::ActionCode::PR_CLOSE
      OperateLogs::Writers.record(self, user: updated_by, action: code)
    elsif state == 'opened' && saved_change_to_state.first == 'closed'
      # Logged synchronously (unlike the git-level reopen work, which stays
      # in PullRequest::ManageJob) so the conversation timeline reflects a
      # reopen immediately instead of waiting on that async job.
      create_operation_log(OperateLog::REOPENED_ACTION)
    end
  end

  def persist_pr_info
    pr_info = PrInfo.find_or_create_by(pull_request_id: id)
    pr_info.update!(body:) if body != pr_info.body
    self.pr_info = pr_info
  end

  def sync_check_state
    refresh_check_state!
  rescue StandardError => e
    Gitskiff::AppLogger.error "Sync check state error[#{id}]: #{e.message}"
  end
end
