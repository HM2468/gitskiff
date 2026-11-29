# frozen_string_literal: true

module Repos
  module PullRequests
    # Reviewer actions outside the "Finish your review" form. A verdict is
    # computed from the appended PrReview rows, never rewritten, so:
    # - accept / reject / neutral are shortcuts for a submitted review
    #   (ReviewSubmitService: approve / request_changes / comment);
    # - dismiss withdraws a standing verdict by appending a dismissed row —
    #   the reviewer withdrawing their own, or a repo admin someone else's.
    #
    # Usage:
    #   svc = Repos::PullRequests::ReviewService.new(repo, current_user, params, pull_request)
    #   svc.accept_check
    #   svc.dismiss(target_id: reviewer.id)
    class ReviewService < Service::RepoBase
      def initialize(repo, current_user, params, pull_request)
        super(repo, current_user, params)
        @pull_request = pull_request
      end

      def accept_check  = submit('approve')
      def reject_check  = submit('request_changes')
      def neutral_check = submit('comment')

      def dismiss(target_id:)
        reviewer = @pull_request.pr_reviewers.find_by(user_id: target_id)
        return failure_response(I18n.t('repos.pull_requests.review.dismiss_not_found')) if reviewer.blank?
        unless reviewer.user_id == current_user.id || can?(current_user, :setting, repo)
          return failure_response(I18n.t('repos.pull_requests.review.dismiss_permission'))
        end

        standing = @pull_request.latest_verdict_reviews[reviewer.user_id]
        return failure_response(I18n.t('repos.pull_requests.review.dismiss_pending')) if standing.nil? || standing.state_dismissed?

        @pull_request.pr_reviews.create!(
          repo:, team_id: repo.team_id.to_i, author_id: reviewer.user_id, dismissed_by: current_user,
          state: 'dismissed', review_head_sha: @pull_request.diff_refs&.head_sha
        )
        @pull_request.update(updated_by_id: current_user.id)
        @pull_request.sync_check_state!
        success_response(I18n.t('repos.pull_requests.review.dismissed', name: reviewer.user&.name))
      end

      private

      def submit(event)
        ReviewSubmitService.new(repo, current_user, @pull_request).call(event:, body: params[:body])
      end

      def success_response(msg)
        { status: true, message: msg, check_state: @pull_request.check_state }
      end

      def failure_response(msg)
        { status: false, message: msg }
      end
    end
  end
end
