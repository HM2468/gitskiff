# frozen_string_literal: true

class Git::PostReceiveJob < ApplicationJob
  queue_as :post_receive
  sidekiq_options retry: 5

  def perform(receipt_id)
    receipt = GitPushReceipt.find(receipt_id)
    repo = begin
      receipt.subject
    rescue ActiveRecord::RecordNotFound
      # Deleted before its push was processed: nothing is left to update,
      # and recovery must stop re-enqueueing the receipt.
      return receipt.discard!('Repository deleted')
    end
    user = receipt.actor
    process_refs(receipt, repo, user)
    receipt.tasks.where(completed_at: nil, enqueued_at: nil).find_each(&:enqueue!)
  rescue => error
    receipt&.update_columns(last_error: "#{error.class}: #{error.message}")
    raise
  end

  private

  def process_refs(receipt, repo, user)
    receipt.with_lock do
      unless receipt.initialized
        repo.repository.expire_tags_cache
        repo.repository.expire_branches_cache
        repo.discover_default_branch
        receipt.reset_task_sequence!('initialize')
        receipt.defer_job(Repos::StatsJob, 'count_repo_size', repo.id)
        if receipt.bulk_push? && receipt.user_updates.any?
          Event.create!(repo:, author: user, team_id: repo.team_id, public: repo.visibility_public?, action: Event::PUSHED,
            created_at: receipt.created_at, source_key: "push:#{receipt.id}:bulk",
            data: { bulk_push: true, ref_count: receipt.user_updates.size, total_commits_count: 0,
                    before: nil, after: nil, ref: nil, commits: [] }, options: { push_receipt: receipt })
          # A bulk push publishes no repo.push_code (one summary event, no push
          # notifications), so Git::MarkRepoChangedJob never runs for it: the
          # backup schedule is marked here
          RepoBackup.mark_changed(repo)
        end
        receipt.update!(initialized: true)
      end
    end

    # Checkpoint each ref together with its DB effects and durable child jobs.
    loop do
      done = receipt.with_lock do
        if receipt.processed?
          true
        else
          update = receipt.updates[receipt.cursor]
          receipt.reset_task_sequence!
          if update
            # Check Git and update branch metadata in order across concurrent receipts.
            repo.lock! if GitObject.branch_ref?(update['ref'])
            options = { push_receipt: receipt, skip_cache: true,
              suppress_activity: receipt.bulk_push?, suppress_hooks: receipt.bulk_push?,
              ip: receipt.metadata['remote_ip'],
              access_type: { 'ssh' => 'ssh_push', 'http' => 'http_push', 'smarthttp' => 'http_push', 'web' => 'web_push' }[receipt.metadata['protocol']] }
            Git::PushService.new.call(repo, user, update['oldrev'], update['newrev'], update['ref'], options)
            receipt.update!(cursor: receipt.cursor + 1, last_error: nil)
            false
          else
            receipt.defer_job(Git::PushCommitsJob, receipt.id)
            receipt.mark_processed!
            true
          end
        end
      end
      break if done
    end
  end
end
