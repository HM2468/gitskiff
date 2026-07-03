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
    self.priority_id ||= 0
    self.team_id  = repo.team_id
  end

  def sync_state_int
    self.state_int = PullRequest::STATE_INT[state] if state_changed?
  end

  def record_create_assign_and_activity
    assigns.find_or_create_by(role: PrReviewer::CREATOR, user_id: author_id)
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
    if title_changed?
      OperateLogs::Writers.record(
        self, user: updated_by,
        action: OperateLogs::ActionCode::PR_CHANGE_TITLE,
        before_change_value: title_was, after_change_value: title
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
    PullRequest::NoteJob.perform_later(:delete_notes, pull_request_id: id)
  end

  def dispatch_post_commit_events
    if transaction_include_any_action?([ :create ])
      PrInfo.find_or_create_by(pull_request_id: id)
      EventBus.publish('pull_request.created', actor: updated_by, subject: self, team:)
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    elsif transaction_include_any_action?([ :update ])
      dispatch_state_change_events
    elsif transaction_include_any_action?([ :destroy ])
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
    end

    if previous_changes.has_key?('state')
      keys = [
        CacheKey.pr_active_count(repo_id),
        "#{Ticket::COUNT_GROUP_TICKETS}#{repo.namespace_id}"
      ]
      Team.find_by(id: repo.team_id)&.expire_pull_request_count_cache if repo&.team_id.present?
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
    if state_changed? && %w[merged closed].include?(state)
      code = state == 'merged' ? OperateLogs::ActionCode::PR_MERGE : OperateLogs::ActionCode::PR_CLOSE
      OperateLogs::Writers.record(self, user: updated_by, action: code)
    end
    log_priority_change if priority_id_changed?
  end

  def persist_pr_info
    pr_info = PrInfo.find_or_create_by(pull_request_id: id)
    pr_info.update!(body:) if body != pr_info.body
    self.pr_info = pr_info
  end

  def sync_assign_states
    new_states = {}
    new_states[:check_state] = current_check_state if pr_assign_num_changed? || review_score_changed?
    update_columns(new_states) unless new_states.empty?
  rescue StandardError => e
    Gitskiff::AppLogger.error "Sync assign states error[#{id}]: #{e.message}"
  end

  def log_priority_change
    code = priority_id_was.to_i == 0 ? OperateLogs::ActionCode::TICKET_SET_PRIORITY : OperateLogs::ActionCode::TICKET_CHANGE_PRIORITY
    OperateLogs::Writers.record(
      self, user: updated_by, action: code,
      before_change_value: priority_id_was.to_s, after_change_value: priority_id.to_s
    )
  end
end
