# frozen_string_literal: true

module Repos
  module PullRequests
    # Handles reviewer / tester / API-reviewer accept, reject, neutral, and reset actions.
    #
    # Extracted from the legacy PullRequestsService; the accept/reject/reset logic
    # is grouped here so it can be tested and extended without touching filter concerns.
    #
    # Usage:
    #   svc = Repos::PullRequests::ReviewService.new(repo, current_user, params, pull_request)
    #   svc.accept_check
    #   svc.reject_check
    #   svc.accept_test
    #   svc.reset_test(target_id: user.id)
    class ReviewService < Service::RepoBase
      def initialize(repo, current_user, params, pull_request)
        super(repo, current_user, params)
        @pull_request = pull_request
      end

      # ---------- accept ----------

      %w[check test api_review].each do |action|
        define_method(:"accept_#{action}") do |force_accept: false|
          run_accept(action, force_accept:)
        end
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

      %w[test api_review].each do |action|
        define_method(:"reset_#{action}") do |target_id: nil|
          run_reset(action, target_id:)
        end
      end

      def reset_check(target_id: nil)
        label = action_label('check')
        assigns = assigns_for('check')
        assign  = assigns.find_by(user_id: current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.reset_permission', action: label))           unless assign.present? && assign.user_id == target_id.to_i

        unless can?(current_user, :manage_readonly_pull_request, repo)
          return failure_response(I18n.t('repos.pull_requests.errors.pr_disabled'))
        end

        if assign.approved?
          @pull_request.reset_assign_result(current_user)
          @pull_request.re_check if @pull_request.can_re_check? && @pull_request.require_check? && !@pull_request.check_approved?
          success_response(I18n.t('repos.pull_requests.review.reset_success', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.reset_not_approved', action: label))
        end
      end

      private

      def run_accept(action, force_accept: false)
        label   = action_label(action)
        assigns = assigns_for(action)
        assign  = assigns.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user
        can_admin = can?(current_user, :setting, repo)
        force_accept = false unless can_admin

        unless assign.present? || can_admin
          return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label))
        end

        if action == 'check' && force_accept && assign&.rejected?
          return failure_response(I18n.t('repos.pull_requests.review.cannot_force_rejected', action: label))
        end

        if assign&.pending? && assign.pass && !force_accept
          poll_passed = @pull_request.send(poll_method_for(action))
          if poll_passed
            @pull_request.send(:"#{action}_pass")
          end
          UserStatistic.pr_statistics_add(repo.team_id, current_user.id, repo.id, action) if repo.in_team?
          return success_response_with_states(I18n.t('repos.pull_requests.review.accepted', action: label))
        end

        if can_admin
          _, add_method, pass_method, log_type = role_methods_for(action)
          unless @pull_request.send(:"is_pending_#{action == 'check' ? 'assignee' : action == 'test' ? 'tester' : 'api_reviewer'}?", current_user)
            assign = @pull_request.send(add_method, current_user.id)
            if @pull_request.errors.present?
              return failure_response(I18n.t('repos.pull_requests.review.accept_failed',
                                              action: label, detail: @pull_request.errors.full_messages.join(' ')))
            end
          end
          assign.pass
          @pull_request.send(pass_method)
          @pull_request.create_operation_log(log_type)
          assigns.update_all(result: PullRequestAssign::ACCEPT)
          @pull_request.expire_assigns_cache
          UserStatistic.pr_statistics_add(repo.team_id, current_user.id, repo.id, action) if repo.in_team?
          success_response_with_states(I18n.t('repos.pull_requests.review.accepted', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.accept_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def run_reject(action)
        label   = action_label(action)
        assigns = assigns_for(action)
        assign  = assigns.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label)) unless assign.present?

        if assign.pending? && assign.reject
          @pull_request.re_check if @pull_request.check_approved? && !@pull_request.check_assign_poll?
          success_response_with_states(I18n.t('repos.pull_requests.review.completed', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.reject_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def run_neutral(action)
        label   = action_label(action)
        assigns = assigns_for(action)
        assign  = assigns.find_by_user_id(current_user.id)
        @pull_request.updated_by = current_user

        return failure_response(I18n.t('repos.pull_requests.review.no_permission', action: label)) unless assign.present?

        if assign.pending? && assign.neutral
          success_response_with_states(I18n.t('repos.pull_requests.review.completed', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.neutral_failed',
                                    action: label, detail: @pull_request.errors.full_messages.join(' ')))
        end
      end

      def run_reset(action, target_id: nil)
        label   = action_label(action)
        assigns = assigns_for(action)
        assign  = assigns.find_by(user_id: current_user.id)
        @pull_request.updated_by = current_user

        unless assign.present? && assign.user_id == target_id.to_i
          return failure_response(I18n.t('repos.pull_requests.review.reset_permission', action: label))
        end

        if assign.approved?
          @pull_request.send(:"reset_#{action}_result", current_user)
          min = case action
                when 'test'       then @pull_request.pr_test_num
                when 'api_review' then @pull_request.pr_api_review_num
                end
          @pull_request.send(:"re_#{action}") if assigns.accepts.count < min
          success_response_with_states(I18n.t('repos.pull_requests.review.reset_success', action: label))
        else
          failure_response(I18n.t('repos.pull_requests.review.reset_not_approved', action: label))
        end
      end

      def assigns_for(action)
        case action
        when 'check'      then @pull_request.assigns.assigners
        when 'test'       then @pull_request.assigns.testers
        when 'api_review' then @pull_request.assigns.api_reviewers
        end
      end

      def action_label(action)
        { 'check' => 'Reviewer', 'test' => 'Tester', 'api_review' => 'API Review' }.fetch(action, 'Reviewer')
      end

      def poll_method_for(action)
        { 'check' => 'check_assign_poll?', 'test' => 'check_test_poll?', 'api_review' => 'check_api_review_poll?' }.fetch(action)
      end

      def role_methods_for(action)
        case action
        when 'check'      then [ 'is_pending_assignee?',    'add_assigner',    'check_pass',      :force_check_pass ]
        when 'test'       then [ 'is_pending_tester?',      'add_tester',      'test_pass',       :force_test_pass ]
        when 'api_review' then [ 'is_pending_api_reviewer?', 'add_api_reviewer', 'api_review_pass', :force_api_review_pass ]
        end
      end

      def success_response(msg)
        { status: true, message: msg,
          check_state: @pull_request.check_state, test_state: @pull_request.test_state,
          api_review_state: @pull_request.api_review_state }
      end

      alias success_response_with_states success_response

      def failure_response(msg)
        { status: false, message: msg }
      end
    end
  end
end
