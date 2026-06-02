# frozen_string_literal: true

module Repos
  module PullRequests
    # Builds an unsaved PullRequest model from request params.
    #
    # Used to populate the new-PR form with defaults (repo, branches, title).
    # Also runs repos_and_branches_valid? so the form can show inline errors.
    #
    # Usage:
    #   pr = Repos::PullRequests::BuildService.new(repo, current_user, params).call
    #   pr.can_be_created  # => true / false
    class BuildService < Service::Base
      def call
        self.pull_request = PullRequest.new
        pull_request.title         = params[:title]
        pull_request.prune_branch  = params[:prune_branch]
        pull_request.author        = current_user
        pull_request.repo          = resolve_target_repo
        pull_request.source        = resolve_source_repo
        pull_request.target_branch = resolve_target_branch
        pull_request.source_branch = resolve_source_branch
        pull_request.can_be_created = repos_and_branches_valid?
        pull_request.close_related_ticket = repo&.pr_close_ticket_enabled?
        pull_request
      end

      private

      def resolve_target_repo = repo

      def resolve_source_repo
        if params[:source_repo].present?
          Repo.find_by(id: params[:source_repo])
        elsif params[:source_user] != params[:target_user]
          repo.user_fork(params[:source_user])
        else
          repo
        end
      end

      def resolve_target_branch = params[:target_branch].presence || repo.default_branch
      def resolve_source_branch = params[:source_branch].presence || params[:branch].presence || resolve_source_repo&.default_branch
    end
  end
end
