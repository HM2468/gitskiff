# frozen_string_literal: true

module PullRequestCallbacks
  extend ActiveSupport::Concern

  included do
    before_save  :normalize_fields
    before_save  :sync_state_int
    after_create :record_create_assign_and_activity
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
    self.priority ||= 0
    self.team_id  = repo.team_id
  end

  def sync_state_int
    self.state_int = PullRequest::STATE_INT[state] if state_changed?
  end

  def record_create_assign_and_activity
    assigns.find_or_create_by(assign_type: 'create', user_id: author_id)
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
    sync_assign_states
  end

  def log_title_and_body_changes
    create_operation_log('update_title') if title_changed?
    create_operation_log('update_body') if body_changed?
  end

  def cleanup_after_destroy
    UserNotification.where(target_type: 'PullRequest', target_id: id.to_s).delete_all
    PullRequest::NoteJob.perform_later(:delete_notes, pull_request_id: id)
  end

  def dispatch_post_commit_events
    if transaction_include_any_action?([ :create ])
      PullRequestInfo.find_or_create_by(pull_request_id: id)
      Notification::DispatchJob.perform_later(:pull_request, action: :new, actor: updated_by_id, target_id: id)
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    elsif transaction_include_any_action?([ :update ])
      dispatch_state_change_events
    elsif transaction_include_any_action?([ :destroy ])
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    end

    if previous_changes.has_key?('state')
      keys = [
        CacheKey.pull_requests_active_count(repo_id),
        "#{Ticket::COUNT_GROUP_TICKETS}#{repo.namespace_id}"
      ]
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
      Rails.cache.delete_multi(keys)
    end
  end

  def dispatch_state_change_events
    return unless previous_changes.has_key?('state')

    changed_state = state
    case changed_state
    when 'closed'
      WebHook.execute(:merge_request_hooks, self, action: 'close')
    when 'merged'
      WebHook.execute(:merge_request_hooks, self, action: 'merge')
    when 'opened'
      if previous_changes['state'].first == 'closed'
        PullRequest::ManageJob.perform_later(:push, id, pusher_id: updated_by_id, branch_type: 'reopen')
        Notification::DispatchJob.perform_later(:pull_request, action: :reopen, actor: updated_by_id, target_id: id)
      end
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
    create_operation_log("#{state}_pr") if state_changed? && %w[merged closed].include?(state)
    create_operation_log('milestone') if milestone_id_changed?
    log_priority_change if priority_changed?
  end

  def persist_pr_info
    pr_info = PullRequestInfo.find_or_create_by(pull_request_id: id)
    pr_info.update!(body:) if body != pr_info.body
    self.pull_request_info = pr_info
  end

  def sync_assign_states
    new_states = {}
    new_states[:check_state]      = current_check_state      if pr_assign_num_changed? || review_score_changed?
    new_states[:test_state]       = current_test_state       if pr_test_num_changed?
    new_states[:api_review_state] = current_api_review_state if pr_api_review_num_changed?
    update_columns(new_states) unless new_states.empty?
  rescue StandardError => e
    Gitskiff::AppLogger.error "Sync assign states error[#{id}]: #{e.message}"
  end

  def log_priority_change
    state_type_name = OperateLog::NOT_SET.include?(priority_was) ? :setting_priority : :change_priority
    operate_logs.create(
      user_id: updated_by_id,
      before_change_value: priority_was,
      after_change_value: priority,
      state_type: TicketOperateLog::STATE_TYPE[state_type_name]
    )
  end
end
