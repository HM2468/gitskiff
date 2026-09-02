# frozen_string_literal: true

module Repos
  module PullRequests
    # Applies query filters to a pull_requests ActiveRecord scope.
    #
    # Extracted from the legacy PullRequestsService to keep filtering concerns
    # separate from the review-action concerns in ReviewService.
    #
    # Usage:
    #   scope = Repos::PullRequests::FilterService.new(repo, params).call
    class FilterService < Service::RepoBase
      def call
        scope = repo.pull_requests
        scope = filter_by_state(scope)
        scope = filter_by_labels(scope)
        scope = filter_by_source_repo(scope)
        scope = filter_by_source_branch(scope)
        scope = filter_by_target_branch(scope)
        sort(scope)
      end

      private

      def filter_by_state(scope)
        case params[:state]
        when 'open'   then scope.opened
        when 'closed' then scope.closed
        when 'merged' then scope.merged
        else scope
        end
      end

      def filter_by_labels(scope)
        params[:label_names].present? ? scope.tagged_with_labels(params[:label_names]) : scope.includes(:labels)
      end

      def filter_by_source_repo(scope)
        ns = params[:source_repo_namespace].to_s
        return scope if ns.blank? || ns.downcase == repo.namespace.path.downcase

        source = Repo.find_with_namespace("#{ns}/#{params[:repo]}")
        scope.where(source_repo: source.try(:id).to_i)
      end

      def filter_by_source_branch(scope)
        params[:source_branch].present? ? scope.where(source_branch: params[:source_branch]) : scope
      end

      def filter_by_target_branch(scope)
        params[:target_branch].present? ? scope.where(target_branch: params[:target_branch]) : scope
      end

      def sort(scope)
        direction = %w[desc asc].include?(params[:direction]) ? params[:direction] : 'asc'
        case params[:sort]
        when 'created', 'created_at'
          scope.order("pull_requests.id #{direction}")
        when 'updated', 'updated_at'
          scope.order("pull_requests.updated_at #{direction}")
        when 'popularity'
          scope.joins("LEFT JOIN comments ON comments.target_id = pull_requests.id AND comments.target_type = 'PullRequest'")
               .group('pull_requests.id')
               .select('pull_requests.*, COUNT(*) AS comment_count')
               .order('comment_count DESC')
        when 'long-running'
          scope.where('pull_requests.updated_at > ?', 1.month.ago).order("pull_requests.updated_at #{direction}")
        else
          scope
        end
      end
    end
  end
end
