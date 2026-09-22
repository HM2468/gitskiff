# frozen_string_literal: true

module Repos
  module PullRequests
    # Handles reviewer accept, reject, neutral, and reset actions.
    #
    # Extracted from the legacy PullRequestsService; the accept/reject/reset logic
    # is grouped here so it can be tested and extended without touching filter concerns.
    #
    # Usage:
    #   svc = Repos::PullRequests::ReviewService.new(repo, current_user, params, pull_request)
    #   svc.accept_check
    #   svc.reject_check
    class ReviewService < Service::RepoBase
      def initialize(repo, current_user, params, pull_request)
        super(repo, current_user, params)
        @pull_request = pull_request
      end

      # ---------- accept ----------

      def accept_check(force_accept: false)
        run_accept('check', force_accept:)
      end

      # ---------- reject ----------

      def reject_check
        run_reject('check')
      end

      # ---------- neutral ----------

      def neutral_check
        run_neutral('check')
      end

      # ---------- reset ----------

      def reset_check(target_id: nil)
        label = action_label('check')
        reviewers = reviewers_for('check')
        reviewer = reviewers.find_by(user_id: current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.reset_permission', action: label))           unless reviewer.present? && reviewer.user_id == target_id.to_i

        unless can?(current_user, :manage_readonly_pull_request, repo)
          return failure_response(I18n.t('repos.pull_requests.errors.pr_disabled'))
        end

        if reviewer.approved?
          @pull_request.reset_reviewer_result(current_user)
          @pull_request.re_check if @pull_request.can_re_check? && @pull_request.require_check? && !@pull_request.check_approved?
          success_response(I18n.t('repos.pull_requests.review.reset_success', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.reset_not_approved', action: label))
        end
      end

      # ---------- dismiss ----------

      # Admin-only: clear another reviewer's standing verdict (typically a
      # blocking "request changes") back to pending, GitHub-dismiss style.
      def dismiss(target_id:)
        return failure_response(I18n.t('repos.pull_requests.review.dismiss_permission')) unless can?(current_user, :setting, repo)

        reviewer = @pull_request.pr_reviewers.reviewers.find_by(user_id: target_id)
        return failure_response(I18n.t('repos.pull_requests.review.dismiss_not_found')) if reviewer.blank?
        return failure_response(I18n.t('repos.pull_requests.review.dismiss_pending')) if reviewer.pending?

        @pull_request.updated_by = current_user
        reviewer.update!(result: 'pending')
        @pull_request.refresh_check_state!
        OperateLogs::Writers.record(
          @pull_request, user: current_user,
          action: OperateLogs::ActionCode::PR_DISMISS_REVIEW,
          after_change_id: reviewer.user_id, reviewer_name: reviewer.user&.name
        )
        success_response(I18n.t('repos.pull_requests.review.dismissed', name: reviewer.user&.name))
      end

      private

      def run_accept(action, force_accept: false)
        label   = action_label(action)
        reviewers = reviewers_for(action)
        reviewer = reviewers.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user
        can_admin = can?(current_user, :setting, repo)
        force_accept = false unless can_admin

        unless reviewer.present? || can_admin
          return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label))
        end

        if force_accept && reviewer&.rejected?
          return failure_response(I18n.t('repos.pull_requests.review.cannot_force_rejected', action: label))
        end

        # AASM non-bang events only mutate in memory; bang versions persist.
        if reviewer&.pending? && reviewer.pass! && !force_accept
          poll_passed = @pull_request.send(poll_method_for(action))
          if poll_passed
            @pull_request.send(:"#{action}_pass")
          end
          UserStatistic.pr_statistics_add(repo.team_id, current_user.id, repo.id, action) if repo.team_scoped?
          return success_response_with_states(I18n.t('repos.pull_requests.review.accepted', action: label))
        end

        if can_admin
          _, add_method, pass_method, log_type = role_methods_for(action)
          unless @pull_request.pending_reviewer?(current_user)
            reviewer = @pull_request.send(add_method, current_user.id)
            if @pull_request.errors.present?
              return failure_response(I18n.t('repos.pull_requests.review.accept_failed',
                                              action: label, detail: @pull_request.errors.full_messages.join(' ')))
            end
          end
          reviewer.pass!
          @pull_request.send(pass_method)
          @pull_request.create_operation_log(log_type)
          reviewers.update_all(result: 'approved')
          UserStatistic.pr_statistics_add(repo.team_id, current_user.id, repo.id, action) if repo.team_scoped?
          success_response_with_states(I18n.t('repos.pull_requests.review.accepted', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.accept_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def run_reject(action)
        label   = action_label(action)
        reviewers = reviewers_for(action)
        reviewer = reviewers.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label)) unless reviewer.present?

        if reviewer.pending? && reviewer.reject!
          @pull_request.re_check if @pull_request.check_approved? && !@pull_request.review_poll_passed?
          success_response_with_states(I18n.t('repos.pull_requests.review.completed', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.reject_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def run_neutral(action)
        label   = action_label(action)
        reviewers = reviewers_for(action)
        reviewer = reviewers.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label)) unless reviewer.present?

        if reviewer.pending? && reviewer.neutral!
          success_response_with_states(I18n.t('repos.pull_requests.review.completed', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.neutral_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def reviewers_for(action)
        @pull_request.pr_reviewers.reviewers
      end

      def action_label(_action)
        'Reviewer'
      end

      def poll_method_for(_action)
        'review_poll_passed?'
      end

      def role_methods_for(_action)
        [ 'pending_reviewer?', 'add_reviewer', 'check_pass', :force_check_pass ]
      end

      def success_response(msg)
        { status: true, message: msg, check_state: @pull_request.check_state }
      end

      alias success_response_with_states success_response

      def failure_response(msg)
        { status: false, message: msg }
      end
    end
  end
end
