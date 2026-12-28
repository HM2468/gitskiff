# frozen_string_literal: true

class Repos::Branches::SyncJob < ApplicationJob
  queue_as :branch
  sidekiq_options retry: 0

  # Push events read per query while looking up who created a branch
  EVENT_PAGE_SIZE = 500

  def perform(repo_id)
    repo = Repo.find_by(id: repo_id)
    return if repo.nil? || repo.empty_repo?

    # Skipped while another sync runs for the repository (Branch.with_sync_lock)
    Branch.with_sync_lock(repo.id) { sync(repo) }
  rescue => ex
    # use sentry here
  end

  private

  def sync(repo)
    return if repo.repository.branch_count == repo.branches.without_deleted.count

    Branch.clean_invalid_branches(repo).each do |raw_branch|
      if raw_branch.name.bytesize > GitObject::Branch::NAME_MAX_LENGTH
        Gitskiff::AppLogger.warn "Repos::Branches::SyncJob:perform branch name limit exceeded, repo_id: #{repo.id} path: #{repo.to_param} branch_name: #{raw_branch.name}"
        next
      end

      handle_branch(repo, raw_branch)
    end
  end

  def handle_branch(repo, raw_branch)
    branch_name = raw_branch.name
    created_at, author_id = find_create_author_info(repo, branch_name)
    author_id ||= repo.creator_id
    created_at ||= Time.current
    Branch.add_or_recovery_by!(repo, author_id, branch_name, raw_branch.commit, created_at:)
  rescue => ex
    # use sentry here
  end

  # [created_at, author_id] of the push that created the branch, from the
  # repository's push events newest first; nil once they run out.
  def find_create_author_info(repo, branch_name)
    before_id = event_last_id + 1
    loop do
      creations, exhausted, before_id = creations_before(repo, before_id)
      return creations[branch_name] if creations.key?(branch_name)
      break if exhausted
    end
  end

  # Fixed for the run: pushes landing meanwhile do not shift the page boundaries
  def event_last_id
    @event_last_id ||= Event.maximum(:id).to_i
  end

  # One page of push events older than before_id, as
  # [ { branch name => [ created_at, author_id ] }, exhausted?, id of the
  # page's oldest event]. Pages are memoized for the run: every branch walks
  # the same events, so each page is read once.
  def creations_before(repo, before_id)
    @creations_before ||= {}
    @creations_before[before_id] ||= begin
      events = Event.includes(:event_data_obj)
                    .where(repo_id: repo.id, action: Event::PUSHED)
                    .where('id < ?', before_id)
                    .order(id: :desc)
                    .limit(EVENT_PAGE_SIZE)
                    .to_a
      creations = events.select(&:created_branch?).to_h { |event| [ event.branch_name, [ event.created_at, event.author_id ] ] }
      [ creations, events.size < EVENT_PAGE_SIZE, events.last&.id ]
    end
  end
end
