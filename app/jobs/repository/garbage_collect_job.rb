# frozen_string_literal: true

# Garbage-collects a repository started from its danger zone
# (Repos::GitGc::StartService): `git gc` with bitmaps and a fresh
# commit-graph through Gitaly, under the repository's GC lock (RepoGitGc).
# The service took the lock and passes its token; the job takes the lock
# again when it was dropped meanwhile (cancelled, or expired in a long
# queue), so a collection never runs with the gate open, and releases it by
# token at the end. The repository size is recounted afterwards. No
# retries: a failed run is started again from the danger zone.
class Repository::GarbageCollectJob < ApplicationJob
  queue_as :git_gc_user_trigger
  sidekiq_options retry: 0

  def perform(repo_id, prune_expire, token = nil)
    repo = Repo.find_by(id: repo_id)
    return unless repo

    # Keeps the service's token while the lock is still the one it took
    token = repo.git_gc_lock || token
    started_at = Time.current
    repo.repository.garbage_collect(true, prune_expire:)
    Gitskiff::AppLogger.info("#{self.class.name}: #{repo.path_with_namespace} garbage collected in #{(Time.current - started_at).round(1)}s")
    repo.async_update_size
  rescue => e
    Gitskiff::AppLogger.error("#{self.class.name}: repo #{repo_id} garbage collection failed: #{e.message}")
    raise
  ensure
    repo.git_gc_unlock(token) if repo
  end
end
