# frozen_string_literal: true

# Repeats what a saved policy's after_commit does for a repository — every
# branch row's protection_state is re-derived from the active policies and the
# open pull requests' cached check_state follows a changed requirement — when
# that in-request sync failed (BranchProtectionPolicy#sync_repository).
# Sidekiq's retries are behind it, so a failure that stays ends in the retries
# and failed sets instead of a log line. The sync is idempotent: it only
# writes rows that differ.
class Repos::SyncBranchProtectionJob < ApplicationJob
  queue_as :branch

  def perform(repo_id)
    repo = Repo.find_by(id: repo_id)
    return unless repo

    BranchProtectionPolicy.sync_repository(repo)
  end
end
