# frozen_string_literal: true

module Repos
  module PullRequests
    # Base class for pull request service objects.
    #
    # Extends Service::RepoBase with PR-specific validation helpers:
    # repo/branch existence checks and duplicate PR detection.
    class BaseService < Service::RepoBase
      private

      attr_accessor :pull_request

      delegate :target_repo, :target_branch,
               :source_repo, :source_branch,
               :target_branch_exists?, :source_branch_exists?,
               :errors,
               to: :pull_request

      # Validate repos and branches, then check for duplicate PRs.
      # Adds errors to the pull_request model; returns false on any failure.
      def repos_and_branches_valid?
        validate_repos!
        validate_branches!

        duplicate = pull_request.duplicate_pull
        return true unless duplicate

        link = ActionController::Base.helpers.link_to(
          "!#{duplicate.iid} #{duplicate.title}",
          Gitskiff::Routes.url_helpers.repo_pull_request_path(
            owner: duplicate.repo.owner_name, repo_path: duplicate.repo.path, iid: duplicate.iid
          )
        )
        raise_error(I18n.t('repos.pull_requests.errors.duplicate', url: link).html_safe)
      rescue Service::ValidationError => ex
        errors.add(:base, ex.message)
        false
      end

      def raise_error(message)
        raise Service::ValidationError, message
      end

      def validate_repos!
        raise_error I18n.t('repos.pull_requests.errors.target_repo_missing')       if target_repo.nil?
        raise_error I18n.t('repos.pull_requests.errors.source_repo_missing')       if source_repo.nil?
        raise_error I18n.t('repos.pull_requests.errors.target_repo_not_ready')     unless target_repo.started?
        raise_error I18n.t('repos.pull_requests.errors.target_repo_gc')            if target_repo.git_gc_locked?
        raise_error I18n.t('repos.pull_requests.errors.pr_disabled')               unless target_repo.pull_requests_enabled?
        raise_error I18n.t('repos.pull_requests.errors.no_write_permission')       unless can?(current_user, :write_pull_request, target_repo)

        unless can?(current_user, :download_code, source_repo)
          pull_request.source_repo = nil
          raise_error I18n.t('repos.pull_requests.errors.no_source_read_permission')
        end

        raise_error I18n.t('repos.pull_requests.errors.target_repo_empty') if target_repo.empty_repo?
        raise_error I18n.t('repos.pull_requests.errors.source_repo_empty') if source_repo.empty_repo?
      end

      def validate_branches!
        raise_error I18n.t('repos.pull_requests.errors.branches_required')                      unless branches_present?
        raise_error I18n.t('repos.pull_requests.errors.same_branch')                             if same_source_and_target?
        raise_error I18n.t('repos.pull_requests.errors.target_branch_missing', branch: target_branch) unless target_branch_exists?
        raise_error I18n.t('repos.pull_requests.errors.source_branch_missing', branch: source_branch) unless source_branch_exists?
        raise_error I18n.t('repos.pull_requests.errors.target_branch_readonly', branch: target_branch) if target_branch_readonly?
      end

      def branches_present?  = target_branch.present? && source_branch.present?
      def same_repo?         = source_repo == target_repo
      def same_source_and_target? = same_repo? && target_branch == source_branch
      def target_branch_readonly? = target_repo.protected_branch_isreadonly?(target_branch)
    end
  end
end
