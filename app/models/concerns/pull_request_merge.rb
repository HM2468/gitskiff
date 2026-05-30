# frozen_string_literal: true

module PullRequestMerge
  extend ActiveSupport::Concern

  def merge_by_commit(user_id, commit_id)
    update_columns(updated_by_id: user_id, merge_commit_sha: commit_id)
    merge
    mark_as_mergeable if unchecked?
  end

  def merge_reference_name
    "#{Gitskiff::Git::PULL_REF_PREFIX}#{iid}/MERGE"
  end

  def merge_commit
    @merge_commit ||= repo.repository.commit(merge_commit_sha) if merge_commit_sha
  end

  def source_can_be_merged?
    if unchecked?
      compare.can_be_merged?
    else
      can_be_merged?
    end
  end

  def can_merge_check?(opts = {})
    draft_status = opts[:include_draft] ? !draft : true
    already_check? && already_test? && already_api_review? && draft_status && pr_blocks_merged?
  end

  def can_merge?(opts = {})
    opened? && can_be_merged? && can_merge_check?(opts)
  end

  def pr_blocks_merged?
    return true unless ref_pull_requests_exists?

    ref_pull_requests_state_with_cache[:merged_count] == ref_pull_requests_state_with_cache[:total_count]
  end

  def ref_pull_request_ids
    @ref_pull_request_ids ||= Rails.cache.fetch(CacheKey.ref_pull_request_ids(id), expires_in: 1.day) do
      ref_pull_requests.order(id: :desc).ids
    end
  end

  def ref_pull_requests_state_with_cache
    total_count = ref_pull_request_ids.size
    state_counts = PullRequest.find(ref_pull_request_ids).map(&:state).tally
    {
      total_count:,
      opened_count: state_counts['opened'].to_i,
      closed_count: state_counts['closed'].to_i,
      merged_count: state_counts['merged'].to_i
    }
  end

  def destroy_source_branch
    return unless prune_branch

    result = Repos::Branches::DestroyService.new(source_repo, author,
                                                branch_name: source_branch, ref_pr_id: id).call
    result.success?
  end

  private

  def after_close
    Notification::DispatchJob.perform_later(:pull_request, action: :close, actor: updated_by_id, target_id: id)
    update_column(:closed_at, Time.now)
    Events::Factory.create_activity(self, Event::CLOSED)
  end

  def after_merge
    Notification::DispatchJob.perform_later(:pull_request, action: :merge, actor: updated_by_id, target_id: id)
    update_column(:closed_at, Time.now)
    close_related_tickets_after_merge if need_close_related_tickets?
    return if merged_event
    Events::Factory.create_activity(self, Event::MERGED, (instance_variable_get(:@user_id) || updated_by_id rescue nil))
  end

  def close_related_tickets_after_merge
    failed_ticket_notes = []
    related_tickets.each do |ticket|
      failed_ticket_notes << "##{ticket.ident}" unless ticket.close_by_pull_request(self)
    end
    self.class.create_note_for_failed_ticket_close(self, failed_ticket_notes)
  end
end
