# frozen_string_literal: true

module Repos
  module GitGc
    # Releases the GC lock of a run that got stuck, from the repository's
    # danger zone. Repo Admin and above (RepoPolicy#git_gc!), and only once
    # the lock has been held for five minutes (Repo#allowed_cancel_git_gc):
    # the job of a run that died would otherwise keep the gate closed for
    # the lock's whole TTL. It does not stop a collection that is still
    # running — it only opens the gate again; the job's own release then
    # finds no lock of its own and leaves it at that.
    class CancelService < Service::RepoBase
      def call
        unless can?(current_user, :git_gc, repo)
          return error(I18n.t('repos.settings.danger.gc_no_permission'), http_status: 403)
        end
        return error(I18n.t('repos.settings.danger.gc_not_running')) unless repo.git_gc_locked?
        return error(I18n.t('repos.settings.danger.gc_cancel_too_early')) unless repo.allowed_cancel_git_gc

        repo.git_gc_unlock
        OperateLogs::Writers.record(repo, user: current_user, action: OperateLogs::ActionCode::REPO_GIT_GC_CANCEL)
        success
      rescue => e
        error(e.message)
      end
    end
  end
end
