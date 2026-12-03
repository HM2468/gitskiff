# frozen_string_literal: true

module Repos
  # Clears a repository back to its empty state: every Git ref (branches,
  # tags) goes — the repository is rebuilt empty on its path — together with
  # the releases and their assets, the pull requests (reviews, check runs,
  # comments), the repository wiki, the issues of a personal repository (a
  # team ticket bound to the repository is only unbound), the uploaded files
  # and the contributions. Settings, members, webhooks, deploy keys, CI
  # bindings, branch protection, labels and the activity log stay; LFS
  # objects are not purged (lfsd offers no delete API). Repo Owner only
  # (RepoPolicy#clear!).
  #
  # The database records go first, in one transaction; the Git repositories
  # are rebuilt afterwards. A failure between the two leaves the history in
  # place with nothing referencing it — running the clear again finishes the
  # job.
  class ClearService < Service::RepoBase
    def initialize(repo, current_user, request: nil)
      @repo         = repo
      @current_user = current_user
      @request      = request
    end

    def call
      unless can?(current_user, :clear, @repo)
        return ServiceResponse.error(message: 'You do not have permission to clear this repository', http_status: 403)
      end
      if @repo.archived?
        return ServiceResponse.error(message: I18n.t('repos.settings.danger.clear_archived'), http_status: 422)
      end

      ActiveRecord::Base.transaction do
        clear_database_records
        OperateLogs::Writers.record(@repo, user: current_user, action: OperateLogs::ActionCode::REPO_CLEAR)
      end

      rebuild_git_repository(@repo.repository, @repo.initial_branch)
      rebuild_wiki
      expire_caches
      Events::Factory.clear_repo(@repo, current_user.id)

      ServiceResponse.success
    rescue => e
      ServiceResponse.error(message: e.message)
    end

    private

    # check_runs reference pull requests, so they go first. The comments of
    # team tickets bound to the repository stay with the tickets
    def clear_database_records
      Checks::Run.where(repo_id: @repo.id).delete_all
      Cicd::IntegrationEvent.where(repo_id: @repo.id).delete_all
      Comment.where(repo_id: @repo.id, target_type: %w[PullRequest Commit]).destroy_all
      PrReviewer.where(repo_id: @repo.id).delete_all
      @repo.pull_requests.destroy_all

      if @repo.team_scoped?
        @repo.issues.update_all(repo_id: 0, updated_at: Time.current)
      else
        @repo.issues.destroy_all
      end

      @repo.releases.destroy_all
      AttachFile.where(attachable_type: 'Repo', attachable_id: @repo.id).destroy_all

      @repo.branches.without_deleted.update_all(protection_state: 'none', protection_source: 'none')
      @repo.branches.destroy_all
      @repo.gpg_signatures.delete_all
      @repo.repo_contributions.delete_all
    end

    # RemoveRepository moves the old history to the storage trash (purged
    # after the retention window); the repository is recreated on its path
    def rebuild_git_repository(repository, initial_branch)
      repository.remove
      begin
        repository.create_repository(initial_branch)
      rescue => e
        # Removed but not recreated: try once more, the repository must not be
        # left without one
        Gitskiff::AppLogger.error("#{self.class.name}#rebuild_git_repository: #{e.message}; retrying create_repository")
        repository.create_repository(initial_branch)
      end
    end

    # The wiki's Git repository is rebuilt empty like the repository's own;
    # its page records go with the old history
    def rebuild_wiki
      return unless (space = @repo.wiki_space)

      space.wiki_nodes.delete_all
      if space.wiki.exists?
        space.wiki.repository.remove
        space.wiki.create_repository
      end
      space.update!(last_updated_at: Time.current)
    end

    def expire_caches
      @repo.reload_repository
      repository = @repo.repository
      repository.expire_cache
      repository.expire_tags_cache
      repository.expire_branches_cache
      repository.expire_default_branch_cache
      repository.expire_size_cache
      repository.expire_exists_cache
      repository.expire_emptiness_caches
      @repo.async_update_size
    end
  end
end
