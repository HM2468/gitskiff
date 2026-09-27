# frozen_string_literal: true

module Repos
  module PullRequests
    # Flat, oldest-first list of every comment on a pull request: conversation
    # comments, inline diff comments and their replies. Other users' draft
    # review comments are hidden, same as the Web conversation.
    #
    # Usage:
    #   comments = Repos::PullRequests::CommentListService.new(pull_request, current_user).call
    class CommentListService
      def initialize(pull_request, current_user)
        @pull_request = pull_request
        @current_user = current_user
      end

      def call
        scope = Comment.where(target: @pull_request)
        draft_ids = PrReview.draft_comment_ids(@pull_request, @current_user)
        scope = scope.where.not(id: draft_ids) if draft_ids.any?
        scope.includes(:author, diff_position: :resolved_user).fresh
      end
    end
  end
end
