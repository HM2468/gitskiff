# frozen_string_literal: true

module Repos
  module PullRequests
    # Builds the nested conversation timeline for a pull request view.
    #
    # Groups comments, operate logs, reviews, and diff-position items into a
    # chronologically sorted list. Result is cached by comment/review/position
    # content hashes so the view renders fast on repeat requests.
    #
    # Usage:
    #   svc  = Repos::PullRequests::ConversationService.new(pull_request, params, current_user, controller)
    #   list = svc.list
    class ConversationService
      include Gitskiff::Routes.url_helpers
      include PunditCan
      include DashboardCommentHelper, DiffJsonHelper, CommentsHelper

      CACHE_VERSION = 1

      attr_reader :current_user, :params, :view_context

      def initialize(pull_request, params, current_user, controller)
        @pull_request = pull_request
        @params       = params
        @current_user = current_user
        @repo         = pull_request.repo
        @is_api_call  = controller.blank?
        @view_context = controller&.view_context

        @comments = pull_request.comments
                                .includes(:author, :repo, :diff_position, :pr_review, reactions: :user)
                                .order('comments.id')

        excluded = PrReview.draft_comment_ids(pull_request, current_user)
        @comments = @comments.where.not(id: excluded) if excluded.present?

        @team = @repo&.team
      end

      def comments_count = @comments.size

      def list
        Rails.cache.fetch(cache_key) { build_list }
      end

      private

      def build_list
        root_comments = pr_root_comments(@comments)
        conv_items = pr_diff_position_to_solve(@pull_request.diff_positions, root_comments)
        root_comments.reject! { |c| c[:diff_position_id].present? }

        return (conv_items + root_comments).sort_by { |i| i[:created_at] } if @is_api_call

        group_review_comments(root_comments, conv_items)
      end

      # Only 1 level of replies is supported, so a review's comments are
      # already flat (every reply's root_id points at the review's root
      # comment) — no need to regroup by ancestor depth.
      def group_review_comments(root_comments, conv_items)
        review_comments = root_comments.select { |c| c[:pr_review] }

        review_comments.each do |rc|
          sub_items = pr_diff_position_to_solve(@pull_request.diff_positions, rc[:descendants])
          rc[:descendants].reject! { |c| c[:diff_position_id].present? }
          rc[:comment] = rc[:descendants] + sub_items
        end

        root_comments.reject! { |c| c[:pr_review] }
        (conv_items + root_comments + review_comments).sort_by { |i| i[:created_at] }
      end

      def cache_key
        [
          "pr-comments-list-#{CACHE_VERSION}",
          @current_user&.id,
          @pull_request.id,
          @comments.to_a.max_by(&:updated_at)&.updated_at.to_i,
          @pull_request.pr_reviews_with_cache.max_by(&:updated_at)&.updated_at.to_i,
          @pull_request.diff_positions.to_a.max_by(&:updated_at)&.updated_at.to_i,
          @comments.size,
          @comments.flat_map(&:reactions).max_by(&:id)&.id.to_i,
          @pull_request.diff_refs.base_sha,
          @pull_request.diff_refs.head_sha,
          @repo&.visibility,
          @repo&.archived?,
          @is_api_call
        ].join('-')
      end
    end
  end
end
