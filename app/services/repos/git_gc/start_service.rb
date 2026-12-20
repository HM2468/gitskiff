# frozen_string_literal: true

module Repos
  module GitGc
    # Starts a garbage collection of the repository from its danger zone.
    # Repo Admin and above (RepoPolicy#git_gc!). Takes the GC lock
    # (RepoGitGc: pushes, merges and web file edits are refused while it is
    # held) and hands its token to Repository::GarbageCollectJob, which runs
    # the Gitaly call and releases the lock with it.
    class StartService < Service::RepoBase
      # git gc --prune: unreachable objects younger than this stay — the
      # window Gitaly advises against concurrent operations that still
      # reference them (GarbageCollectRequest.prune_expire)
      PRUNE_EXPIRE = 24.hours

      def call
        unless can?(current_user, :git_gc, repo)
          return error(I18n.t('repos.settings.danger.gc_no_permission'), http_status: 403)
        end
        return error(I18n.t('repos.settings.danger.gc_in_progress')) if repo.git_gc_locked?

        token = repo.git_gc_lock
        return error(I18n.t('repos.settings.danger.gc_in_progress')) unless token

        begin
          repo.async_git_gc(PRUNE_EXPIRE.ago.iso8601, token)
        rescue => e
          # Nothing will run: the gate must not stay closed
          repo.git_gc_unlock(token)
          raise e
        end
        OperateLogs::Writers.record(repo, user: current_user, action: OperateLogs::ActionCode::REPO_GIT_GC)
        success
      rescue => e
        error(e.message)
      end
    end
  end
end
