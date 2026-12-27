# frozen_string_literal: true

module Repos
  module PullRequests
    # Opens a pull request that reverts a merged one.
    #
    # The revert branch starts at the commit the merged pull request landed on
    # (not at the current target tip) and takes one commit that restores the
    # tree of merged_base_sha, so creating it never conflicts; whatever changed
    # since shows up as conflicts of the new pull request.
    #
    # Usage:
    #   result = Repos::PullRequests::RevertService.new(repo, current_user).call(pull_request)
    #   result.success?  # => true, result.payload[:pull_request]
    class RevertService < BaseService
      LOCK_TTL = 5.minutes
      BRANCH_PREFIX = 'revert-pr-'
      TITLE_LIMIT = 255

      RevertError = Class.new(Service::ValidationError)

      def call(original)
        @original = original
        # A branch, a commit and a pull request in one request: a fixed number of
        # writes above the per-request Gitaly limit, not an n+1
        Gitaly::Client.allow_n_plus_1_calls do
          with_lock do
            validate!
            success(payload: { pull_request: revert! })
          end
        end
      rescue Service::ValidationError => ex
        error(ex.message)
      rescue GitObject::PreReceiveError => ex
        error(ex.message)
      rescue GitObject::Repository::RevertEmptyError
        error(message_for('revert_empty'))
      rescue GitObject::CommandError, GitObject::CommitError, GitObject::Repository::GitError => ex
        Gitskiff::AppLogger.error("#{self.class.name} pr=#{original.id}: #{ex.class}: #{ex.message}")
        error(message_for('revert_failed'))
      end

      private

      attr_reader :original

      def validate!
        raise_error message_for('revert_no_permission') unless can?(current_user, :revert, original) &&
                                                               can?(current_user, :write_pull_request, repo)
        raise_error message_for('revert_unavailable') unless original.revertible?
        unless target_tip
          raise_error message_for('target_branch_missing', branch: original.target_branch)
        end
        raise_error message_for('revert_history_rewritten', branch: original.target_branch) unless still_landed?

        existing = original.active_revert
        raise_error message_for('revert_exists', iid: existing.iid) if existing
      end

      # One revert of a pull request at a time: a double submit would otherwise
      # open two
      def with_lock
        redis = Gitskiff::Application.config.redis_cratos
        key = "pr-revert:#{original.id}"
        token = SecureRandom.hex(16)
        raise_error message_for('revert_in_progress') unless redis.set(key, token, ex: LOCK_TTL.to_i, nx: true)

        begin
          yield
        ensure
          redis.del(key) if redis.get(key) == token
        end
      end

      def revert!
        branch = create_branch!
        created = nil
        begin
          revert_commit!(branch)
          created = create_pull_request!(branch)
        ensure
          delete_branch(branch) unless created
        end
      end

      def create_branch!
        name = free_branch_name
        result = Repos::Branches::CreateService.new(repo, current_user, branch_name: name, ref: tip).call
        raise_error result.message unless result.success?

        name
      end

      def free_branch_name
        base = "#{BRANCH_PREFIX}#{original.iid}"
        (1..).each do |n|
          name = n == 1 ? base : "#{base}-#{n}"
          return name unless repo.repository.branch_exists?(name) || repo.branches.without_deleted.exists?(name:)
        end
      end

      def revert_commit!(branch)
        repo.repository.revert(current_user, repo.repository.commit(tip), branch, commit_message,
                               base_commit_id: info.merged_base_sha)
        repo.repository.expire_branches_cache
      end

      def create_pull_request!(branch)
        service = CreateService.new(repo, current_user, {
          title:, body: "Reverts !#{original.iid}", source_branch: branch,
          target_branch: original.target_branch, prune_branch: true
        })
        service.reverted_pull_request = original
        pull_request = service.call
        # The blocking-reference limit answers with a ServiceResponse; a revert
        # passes none, so this is always the record
        raise_error pull_request.errors.full_messages.to_sentence unless pull_request.persisted?

        pull_request
      end

      # Best effort: the failure being reported matters more than this one
      def delete_branch(name)
        Repos::Branches::DestroyService.new(repo, current_user, branch_name: name).call
      rescue StandardError => e
        Gitskiff::AppLogger.warn("#{self.class.name}#delete_branch #{name}: #{e.message}")
      end

      def title = "Revert \"#{original.title}\"".truncate(TITLE_LIMIT)

      def commit_message
        "#{title}\n\nThis reverts pull request !#{original.iid} (#{info.merged_base_sha}..#{tip}).\n"
      end

      def info = original.pr_info

      def tip = info.merged_commit_shas.last

      def target_tip
        repo.repository.raw_repository.find_branch(original.target_branch)&.target
      end

      def still_landed?
        raw = repo.repository.raw_repository
        raw.commit(tip).present? && raw.ancestor?(tip, target_tip)
      end

      def message_for(key, **options) = I18n.t("repos.pull_requests.errors.#{key}", **options)
    end
  end
end
