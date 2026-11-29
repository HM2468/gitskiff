# frozen_string_literal: true

module Repos
  module PullRequests
    # GitHub-style "Finish your review": one call carrying an optional comment
    # body plus the review verdict (comment / approve / request_changes).
    # Shared by the Web review form and API v2. can_review? is the shared
    # guard with the Submit review render condition.
    #
    # Usage:
    #   result = Repos::PullRequests::ReviewSubmitService.new(repo, current_user, pull_request)
    #                                                    .call(event: 'approve', body: 'LGTM')
    #   result[:status]  # => true / false
    class ReviewSubmitService
      EVENTS = %w[comment approve request_changes].freeze

      def initialize(repo, current_user, pull_request)
        @repo         = repo
        @current_user = current_user
        @pull_request = pull_request
      end

      def call(event:, body: nil)
        return failure(I18n.t('repos.pull_requests.review.submit_not_reviewer')) unless @pull_request.can_review?(@current_user)

        body = body.to_s.strip
        result =
          case event.to_s
          when 'comment'
            body.blank? ? failure(I18n.t('repos.pull_requests.review.comment_required')) : { status: true, message: I18n.t('repos.pull_requests.review.submitted') }
          when 'approve'
            review_service.accept_check
          when 'request_changes'
            review_service.reject_check
          else
            failure('Unknown review event')
          end

        return result unless result[:status] && body.present?

        comment = Comments::CreateService.new(@repo, @current_user, {
          comment: { body:, target_id: @pull_request.id, target_type: 'PullRequest', repo_id: @repo.id }
        }).call
        return failure(comment.errors.full_messages.join(', ')) unless comment.persisted?

        if event.to_s == 'comment'
          OperateLogs::Writers.record(@pull_request, user: @current_user, action: OperateLogs::ActionCode::PR_REVIEW_COMMENTED)
        end
        result
      end

      private

      def review_service
        ReviewService.new(@repo, @current_user, {}, @pull_request)
      end

      def failure(message) = { status: false, message: }
    end
  end
end
