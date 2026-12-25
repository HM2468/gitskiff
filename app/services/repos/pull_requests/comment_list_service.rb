# frozen_string_literal: true

module Repos
  module PullRequests
    # Flat, oldest-first list of every comment on a pull request: conversation
    # comments, inline diff comments and their replies. A review is created
    # submitted (there is no draft state), so the list hides nothing from
    # anyone; current_user only stays in the signature for the callers.
    #
    # Usage:
    #   comments = Repos::PullRequests::CommentListService.new(pull_request, current_user).call
    class CommentListService
      def initialize(pull_request, current_user)
        @pull_request = pull_request
        @current_user = current_user
      end

      def call
        Comment.where(target: @pull_request).includes(:author, diff_position: :resolved_user).fresh
      end
    end
  end
end
