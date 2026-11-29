# frozen_string_literal: true

module Repos
  module PullRequests
    # GitHub-style "Finish your review": one call carrying an optional summary
    # plus the review verdict (comment / approve / request_changes). Adds one
    # PrReview row — reviews are only ever appended; the reviewer's verdict is
    # computed from them (PrReviewable#review_verdicts). Shared by the Web
    # review form and API v2; can_review? is the shared guard with the Submit
    # review render condition.
    #
    # head_sha is the head the reviewer looked at (the review form carries the
    # one of the page, the API takes commit_id). An approval or a change
    # request for an older head is refused with code :stale_head and the
    # current head, so the reviewer can confirm and resubmit for it. Without
    # head_sha the current head is used.
    #
    # Usage:
    #   result = Repos::PullRequests::ReviewSubmitService.new(repo, current_user, pull_request)
    #                                                    .call(event: 'approve', body: 'LGTM', head_sha:)
    #   result[:status]  # => true / false
    #   result[:review]  # => the new PrReview
    class ReviewSubmitService
      EVENTS = %w[comment approve request_changes].freeze
      STATES = { 'comment' => 'commented', 'approve' => 'approved', 'request_changes' => 'changes_requested' }.freeze

      def initialize(repo, current_user, pull_request)
        @repo         = repo
        @current_user = current_user
        @pull_request = pull_request
      end

      def call(event:, body: nil, head_sha: nil)
        return failure(I18n.t('repos.pull_requests.review.submit_not_reviewer')) unless @pull_request.can_review?(@current_user)
        return failure('Unknown review event') unless EVENTS.include?(event.to_s)

        state = STATES.fetch(event.to_s)
        body  = body.to_s.strip
        return failure(I18n.t('repos.pull_requests.review.comment_required')) if state == 'commented' && body.blank?

        current_head = @pull_request.diff_refs&.head_sha
        if state != 'commented' && head_sha.present? && head_sha != current_head
          return stale_head(head_sha, current_head)
        end

        review = nil
        ActiveRecord::Base.transaction do
          comment = create_summary(body) if body.present?
          review = @pull_request.pr_reviews.create!(
            repo: @repo, team_id: @repo.team_id.to_i, author: @current_user, state:,
            review_head_sha: head_sha.presence || current_head, root_comment_id: comment&.id
          )
        end

        @pull_request.update(updated_by_id: @current_user.id)
        @pull_request.sync_check_state!
        if state == 'approved'
          EventBus.publish('pull_request.review_passed', actor: @current_user, subject: @pull_request, team: @pull_request.team)
        end
        { status: true, message: I18n.t("repos.pull_requests.review.submitted_#{state}"), review:,
          check_state: @pull_request.check_state }
      rescue ActiveRecord::RecordInvalid => e
        failure(e.record.errors.full_messages.join(', '))
      end

      private

      # The summary is a regular PR comment, so mentions, activity and the
      # comment count work as for any comment; the review points at it
      def create_summary(body)
        comment = Comments::CreateService.new(@repo, @current_user, {
          comment: { body:, target_id: @pull_request.id, target_type: 'PullRequest', repo_id: @repo.id }
        }).call
        raise ActiveRecord::RecordInvalid, comment unless comment.persisted?

        comment
      end

      def stale_head(reviewed, current)
        { status: false, code: :stale_head, head_sha: current,
          message: I18n.t('repos.pull_requests.review.stale_head', from: reviewed.to_s.first(7), to: current.to_s.first(7)) }
      end

      def failure(message) = { status: false, message: }
    end
  end
end
