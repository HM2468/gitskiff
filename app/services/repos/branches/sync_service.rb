# frozen_string_literal: true

module Repos
  module Branches
    # Syncs the SQL Branch table to match the live Gitaly branch list.
    #
    # Runs under the repository's branch-sync lock (Branch.with_sync_lock),
    # so it never overlaps Repos::Branches::SyncJob or another run; a call that finds
    # the lock taken returns success without syncing. Branches whose names
    # exceed the byte limit are skipped and logged.
    #
    # Usage:
    #   result = Repos::Branches::SyncService.new(repo, current_user).call
    #   result.success?  # => true / false
    class SyncService < Service::RepoBase
      def call
        return error(I18n.t('repos.branches.errors.repo_empty')) if repo.empty_repo?

        Branch.with_sync_lock(repo.id) { perform_sync }
        success
      rescue => ex
        Gitskiff::AppLogger.error(
          service:  self.class.name,
          repo_id:  repo.id,
          error:    ex.class.name,
          message:  ex.message
        )
        error(I18n.t('repos.branches.errors.sync_failed'))
      end

      private

      def perform_sync
        Branch.clean_invalid_branches(repo).each do |raw_branch|
          if raw_branch.name.bytesize > GitObject::Branch::NAME_MAX_LENGTH
            Gitskiff::AppLogger.warn(
              "#{self.class.name}: branch name exceeds limit " \
              "(repo_id=#{repo.id}, branch=#{raw_branch.name})"
            )
            next
          end

          Branch.add_or_recovery_by!(repo, current_user&.id, raw_branch.name, raw_branch.commit)
        rescue => ex
          Gitskiff::AppLogger.warn(
            "#{self.class.name}: failed to sync branch #{raw_branch.name} " \
            "in repo #{repo.id}: #{ex.message}"
          )
        end
      end
    end
  end
end
