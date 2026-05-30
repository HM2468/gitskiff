# frozen_string_literal: true

module Repos
  module Branches
    # Syncs the SQL Branch table to match the live Gitaly branch list.
    #
    # Uses a distributed cache lock to prevent concurrent sync runs on the same
    # repository. Branches whose names exceed the byte limit are skipped and a
    # flag is written to cache so the UI can surface a warning.
    #
    # Usage:
    #   result = Repos::Branches::SyncService.new(repo, current_user).call
    #   result.success?  # => true / false
    class SyncService < Service::RepoBase
      def call
        return error(I18n.t('repos.branches.errors.repo_empty')) if repo.empty_repo?
        return success if sync_locked?

        acquire_lock
        perform_sync
        success
      rescue => ex
        Gitskiff::AppLogger.error(
          service:  self.class.name,
          repo_id:  repo.id,
          error:    ex.class.name,
          message:  ex.message
        )
        error(I18n.t('repos.branches.errors.sync_failed'))
      ensure
        release_lock
      end

      private

      def perform_sync
        limit_exceeded = false

        Branch.clean_invalid_branches(repo).each do |raw_branch|
          if raw_branch.name.bytesize > Gitskiff::Git::Branch::NAME_MAX_LENGTH
            limit_exceeded = true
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

        flag_name_limit_exceeded if limit_exceeded
      end

      def flag_name_limit_exceeded
        Rails.cache.write(CacheKey.branch_name_limit_key(repo.id), true, expires_in: 1.week)
      end

      def sync_locked?
        Rails.cache.read(CacheKey.repo_branch_sync_lock_key(repo.id))
      end

      def acquire_lock
        Rails.cache.write(CacheKey.repo_branch_sync_lock_key(repo.id), true, expires_in: 1.hour)
      end

      def release_lock
        Rails.cache.delete(CacheKey.repo_branch_sync_lock_key(repo.id))
      end
    end
  end
end
