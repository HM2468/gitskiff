# frozen_string_literal: true

class Branch::SyncJob < ApplicationJob
  queue_as :branch
  sidekiq_options retry: 0

  def perform(repo_id)
    return unless (repo = Repo.find_by(id: repo_id))
    return if Rails.cache.read(CacheKey.repo_branch_sync_lock_key(repo_id))

    Rails.cache.write(CacheKey.repo_branch_sync_lock_key(repo_id), true, expires_in: 1.hours)

    return if repo.empty_repo?

    branch_count = repo.repository.branch_count
    repo_branch_count = repo.branches.without_deleted.count
    return if branch_count == repo_branch_count

    branches = Branch.clean_invalid_branches(repo)

    limit_exceeded = false
    branches.each do |raw_branch|
      branch_name = raw_branch.name
      if branch_name.size > Gitskiff::Git::Branch::NAME_MAX_LENGTH
        limit_exceeded = true
        Gitskiff::AppLogger.warn "Branch::SyncJob:perform branch name limit exceeded ,repo_id: #{repo.id} path: #{repo.to_param} branch_name: #{branch_name}}"
        next
      end

      handle_branch(repo, raw_branch)
    end
    Rails.cache.write(CacheKey.branch_name_limit_key(repo.id), true, expires_in: 1.week) if limit_exceeded
  rescue => ex
    # use sentry here
  ensure
    Rails.cache.delete(CacheKey.repo_branch_sync_lock_key(repo_id))
  end

  private

  def handle_branch(repo, raw_branch)
    branch_name = raw_branch.name
    created_at, author_id = find_create_author_info(repo, branch_name)
    author_id ||= repo.creator_id
    created_at ||= Time.now
    Branch.add_or_recovery_by!(repo, author_id, branch_name, raw_branch.commit, created_at:)
  rescue => ex
    # use sentry here
  end

  def find_create_author_info(repo, branch_name)
    batch_size = 500
    last_id = event_last_id + 1
    loop do
      events, is_break, events_last_id = Rails.cache.fetch(CacheKey.tmp_branch_sync_repo_event(repo.id, last_id), expires_in: 1.hours) do
        events = Event.includes(:event_data_obj).where(repo_id: repo.id, action: Event::PUSHED).where('id < ?', last_id).order(id: :desc).limit(batch_size)
        events_last_id = events.last&.id
        is_break = events.length < batch_size
        events.filter! { |event| event.created_branch? }
        event_data = {}
        events.each { |event| event_data[event.branch_name] = [ event.created_at, event.author_id ] }
        [ event_data, is_break, events_last_id ]
      end
      return events[branch_name] if events.key?(branch_name)
      break if is_break
      last_id = events_last_id
    end
  end

  def event_last_id
    @event_last_id ||= Event.last.id
  end
end
