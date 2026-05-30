# frozen_string_literal: true

module Repos
  module PullRequests
    # Updates pull request attributes: title, body, labels, assignees,
    # target branch, draft state, merge options, and blocking PR dependencies.
    #
    # Usage:
    #   result = Repos::PullRequests::UpdateService.new(repo, current_user, params).call(pull_request)
    #   result.success?  # => true / false
    class UpdateService < Service::Base
      PERMITTED_PARAMS = %i[
        title body milestone_id label_names priority state_event
        prune_branch close_related_ticket
        pr_assign_num pr_test_num pr_api_review_num review_score
      ].freeze

      def call(pull_request)
        @pull_request = pull_request

        return error(I18n.t('errors.bad_request'))     unless params.is_a?(Hash)
        return error(I18n.t('errors.forbidden'))       unless can?(current_user, :modify_pull_request, pull_request)

        attrs = build_attrs
        apply_squash_option
        handle_target_branch_change

        PullRequest.transaction do
          pull_request.updated_by_id = current_user.id
          update_assignees(pull_request)
          update_testers(pull_request)
          update_api_reviewers(pull_request)
          attrs.merge!(
            check_state:      pull_request.current_check_state,
            test_state:       pull_request.current_test_state,
            api_review_state: pull_request.current_api_review_state
          )

          if params.key?('ref_pull_request_numbers') && update_blocking_prs(pull_request) == :limit_exceeded
            return error(I18n.t('repos.pull_requests.errors.too_many_blocks', max: PullRequestBlock::MAX_REF_COUNT))
          end

          pull_request.update!(attrs)
        end

        update_related_tickets(pull_request) if params[:state_event] != 'close'
        pull_request.update_attribute(:updated_at, Time.current)
        success(payload: { pull_request: })
      rescue ActiveRecord::RecordInvalid => ex
        error(ex.message)
      rescue PullRequestAssign::ForbiddenCancelCodeOwnerAssign
        error(I18n.t('repos.pull_requests.errors.cannot_cancel_code_owner'))
      rescue Service::ValidationError => ex
        error(ex.message)
      end

      private

      def build_attrs
        attrs = params.slice(*PERMITTED_PARAMS)
        attrs[:label_ids] = normalise_label_ids(params[:label_ids]) unless params[:label_ids].nil?
        # Merged PRs can only update cosmetic fields.
        attrs = attrs.slice(:title, :body, :milestone_id, :label_ids, :label_names, :priority) if pull_request.merged?
        attrs.delete(:pr_assign_num)     unless current_user.can_change_pr_assigner?(pull_request) && pull_request.num_strategy?
        attrs.delete(:review_score)      unless current_user.can_change_pr_assigner?(pull_request) && pull_request.score_strategy?
        attrs.delete(:pr_test_num)       unless current_user.can_change_pr_tester?(pull_request)
        attrs.delete(:pr_api_review_num) unless current_user.can_change_pr_api_reviewer?(pull_request)
        attrs[:draft] = params[:draft]   unless params[:draft].nil?
        attrs
      end

      def apply_squash_option
        pull_request.squash_merge_choose = params[:squash_merge_choose] if params[:squash_merge_choose].present?
      end

      def handle_target_branch_change
        new_branch = params[:target_branch].presence
        return unless new_branch && new_branch != pull_request.target_branch
        return unless current_user.can_change_pr_target_branch?(pull_request)

        pull_request.target_branch = new_branch
        validate_branches!
        pull_request.save!

        Repos::PullRequests::ReloadDiffsService.new(pull_request, current_user.id)
                                               .call(branch_type: OperateLog::CHANGE_TARGET_BRANCH_STR)
        sync_assigns_for_target_branch_change(pull_request, new_branch)
        Repos::CodeOwners::CheckService.new(pull_request).call
      end

      def sync_assigns_for_target_branch_change(pull_request, target_branch)
        rule = Repos::ReviewRules::MatchService.new(pull_request.repo, target_branch).call
        return unless rule.present?

        current_assigners  = pull_request.assigns.assigners.index_by(&:user_id)
        matched_assigners  = rule.repo_pr_assigns.assigners.index_by(&:user_id)
        matched_tester_ids = rule.repo_pr_assigns.testers.pluck(:user_id)
        current_tester_ids = pull_request.assigns.testers.pluck(:user_id)

        if rule.strategy != pull_request.review_strategy
          delete_ids  = current_assigners.keys
          create_ids  = matched_assigners.keys
        else
          delete_ids = current_assigners.keys - matched_assigners.keys
          create_ids = matched_assigners.keys - current_assigners.keys
          # Re-sync users whose score changed.
          (current_assigners.keys & matched_assigners.keys).each do |uid|
            if current_assigners[uid].score != matched_assigners[uid].score
              delete_ids << uid
              create_ids << uid
            end
          end
        end

        pull_request.delete_tester(current_tester_ids - matched_tester_ids)
        pull_request.delete_assigner(delete_ids, force_remove_code_owner: true)
        (matched_tester_ids - current_tester_ids).each { |uid| pull_request.add_tester(uid) }
        create_ids.each { |uid| pull_request.add_assigner(uid, score: matched_assigners[uid].score.to_i) }

        pull_request.update_columns(
          review_strategy:  rule.strategy,
          review_score:     rule.score? ? rule.review_condition : PullRequestAssign::DEFAULT_SCORE,
          pr_assign_num:    rule.num?   ? rule.review_condition : PullRequestAssign::DEFAULT_SCORE,
          pr_test_num:      rule.test_condition,
          pr_api_review_num: rule.api_review_condition
        )
      end

      def update_assignees(pull_request)
        return unless current_user.can_change_pr_assigner?(pull_request)

        user_ids, score_map = format_reviewer_params
        return if user_ids.nil?

        pull_request.update_assigner(user_ids, score_map:)
        pull_request.sync_update_assign_num   if pull_request.num_strategy?
        pull_request.sync_update_assign_score if pull_request.score_strategy?
      end

      def update_testers(pull_request)
        return if params[:tester_id].nil?
        return unless current_user.can_change_pr_tester?(pull_request)

        pull_request.update_tester(params[:tester_id].to_s.split(',').map(&:to_i))
        pull_request.sync_update_test_num
      end

      def update_api_reviewers(pull_request)
        return if params[:api_reviewer_id].nil?
        return unless current_user.can_change_pr_api_reviewer?(pull_request)

        pull_request.update_api_reviewer(params[:api_reviewer_id].to_s.split(',').map(&:to_i))
        pull_request.sync_update_api_review_num
      end

      def update_related_tickets(pull_request)
        ticket_ids = params[:related_ticket_id].to_s.split(',')
        return if ticket_ids.blank?

        scope = repo.team.present? ? repo.team.tickets : repo.tickets
        scope.where(id: ticket_ids).pluck(:id).each do |ticket_id|
          TaskAssignment.find_or_create_by(
            targetable_id: ticket_id, targetable_type: 'Ticket',
            assignmentable_id: pull_request.id, assignmentable_type: 'PullRequest',
            task_type: 'relatedticket'
          )
        end
      end

      def update_blocking_prs(pull_request)
        return pull_request.remove_blocking_prs if params[:ref_pull_request_numbers].blank?

        numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
        return :limit_exceeded if numbers.size > PullRequestBlock::MAX_REF_COUNT

        prs = repo.pull_requests.where(iid: numbers)
        pull_request.add_blocking_prs(prs)
        pull_request.remove_blocking_prs(prs) if pull_request.save!
        nil
      end

      def format_reviewer_params
        return [ nil, {} ] if params[:assignee_id].nil? && params[:reviewers].nil?

        user_ids  = []
        score_map = {}
        score_for = ->(s) {
          v = PullRequestAssign::SUPPORT_SCORE.include?(s) ? s : PullRequestAssign::REVIEWER_SCORE
          pull_request.score_strategy? ? v : PullRequestAssign::DEFAULT_SCORE
        }

        if params[:reviewers].present?
          params[:reviewers].each { |r| user_ids << r[:user_id]; score_map[r[:user_id]] = score_for.(r[:score]) }
        elsif params[:assignee_id].present?
          params[:assignee_id].to_s.split(',').each { |uid| user_ids << uid.to_i; score_map[uid.to_i] = score_for.(PullRequestAssign::REVIEWER_SCORE) }
        end

        code_owner_ids = pull_request.code_owner_assigns.pluck(:user_id)
        [ (user_ids + code_owner_ids).uniq, score_map ]
      end

      def normalise_label_ids(val)
        val.is_a?(Array) ? val : val.split(',')
      end
    end
  end
end
