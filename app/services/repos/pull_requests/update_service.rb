module PullRequests
  class UpdateService < BaseService
    def pull_request_params
      [
        :title,
        :body,
        :milestone_id,
        :label_names,
        :priority,
        :state_event,
        :prune_branch,
        :close_related_ticket,
        :pr_assign_num,
        :pr_test_num,
        :pr_api_review_num,
        :review_score
      ]
    end

    def call(pull_request)
      @pull_request = pull_request

      return error('Parameter Error') unless params.is_a?(Hash)
      return error('No operation permission') unless can?(current_user, :modify_pull_request, pull_request)

      attrs = params.slice(*pull_request_params)
      attrs[:label_ids] = params[:label_ids].is_a?(Array) ? params[:label_ids] : params[:label_ids].split(',') unless params[:label_ids].nil?
      attrs = attrs.slice(:title, :body, :milestone_id, :label_ids, :label_names, :priority) if pull_request.merged?
      attrs.delete(:pr_assign_num) unless current_user.can_change_pr_assigner?(pull_request) && pull_request.num_strategy?
      attrs.delete(:review_score) unless current_user.can_change_pr_assigner?(pull_request) && pull_request.score_strategy?
      attrs.delete(:pr_test_num) unless current_user.can_change_pr_tester?(pull_request)
      attrs.delete(:pr_api_review_num) unless current_user.can_change_pr_api_reviewer?(pull_request)

      attrs.merge!(draft: params[:draft]) unless params[:draft].nil?

      pr_squash_options(pull_request)

      change_target_branch

      PullRequest.transaction do
        pull_request.updated_by_id = current_user.id
        handle_assign_refs(pull_request)
        attrs.merge!(
          check_state:      pull_request.current_check_state,
          test_state:       pull_request.current_test_state,
          api_review_state: pull_request.current_api_review_state
        )
        if params.keys.include?('ref_pull_request_numbers') && update_pull_request_blocks(pull_request) == 'error'
          return error(('Pull Request dependencies support up to %{max_ref_count}. If you need more, please provide feedback in the feedback repository.' % { max_ref_count: PullRequestBlock::MAX_REF_COUNT }))
        end

        pull_request.update!(attrs)
      end

      if params[:state_event] != 'close'
        handle_changes(pull_request)
      end
      success(message: 'Pull Request update successful')
    rescue ActiveRecord::RecordInvalid => e
      error(e.message)
    rescue PullRequestAssign::ForbiddenCancelCodeOwnerAssign
      error('Cannot cancel review assignment of Code Owner')
    rescue ::PullRequests::BaseService::ValidationError => e
      error(e.message)
    end

    def pr_squash_options(pull_request)
      if params[:squash_merge_choose].present?
        pull_request.squash_merge_choose = params[:squash_merge_choose]
      end
    end

    private

    def change_target_branch
      return unless target_branch = params[:target_branch].presence
      return if target_branch == pull_request.target_branch
      return unless current_user.can_change_pr_target_branch?(pull_request)

      pull_request.target_branch = target_branch
      validate_branches!
      pull_request.save!

      ::PullRequests::ReloadDiffsService.new(pull_request, current_user.id).call(branch_type: OperateLog::CHANGE_TARGET_BRANCH_STR)

      handle_assigns_by_target_branch_changed(pull_request, target_branch)

      Repos::CodeOwners::CheckService.new(pull_request).call
    end

    def handle_assigns_by_target_branch_changed(pull_request, target_branch)
      matched_rule = Repos::ReviewRules::MatchService.new(pull_request.repo, target_branch).call
      return unless matched_rule.present?

      current_assigns = pull_request.assigns.assigners
      current_assign_ids = current_assigns.pluck(:user_id)
      _current_assigns = current_assigns.index_by(&:user_id)

      matched_assigns = matched_rule.repo_pr_assigns.assigners
      matched_assign_ids = matched_assigns.map(&:user_id)
      _matched_assigns = matched_assigns.index_by(&:user_id)

      matched_test_ids = matched_rule.repo_pr_assigns.testers.pluck(:user_id)
      current_tester_ids = pull_request.assigns.testers.pluck(:user_id)
      delete_tester_ids = current_tester_ids - matched_test_ids
      create_tester_ids = matched_test_ids - current_tester_ids

      if matched_rule.strategy != pull_request.review_strategy
        delete_assigner_ids = current_assign_ids
        create_assigner_ids = matched_assign_ids
      else
        delete_assigner_ids =  current_assign_ids - matched_assign_ids
        create_assigner_ids = matched_assign_ids - current_assign_ids

        (current_assign_ids & matched_assign_ids).each do |user_id|
          if _current_assigns[user_id].score != _matched_assigns[user_id].score
            delete_assigner_ids << user_id
            create_assigner_ids << user_id
          end
        end
      end

      pull_request.delete_tester(delete_tester_ids)
      pull_request.delete_assigner(delete_assigner_ids, force_remove_code_owner: true)

      create_tester_ids.each do |user_id|
        pull_request.add_tester(user_id)
      end
      create_assigner_ids.each do |user_id|
        pull_request.add_assigner(user_id, score: _matched_assigns[user_id].score.to_i)
      end

      strategy = matched_rule.strategy
      attrs = {
        pr_test_num: matched_rule.test_condition,
        pr_api_review_num: matched_rule.api_review_condition,
        review_strategy: strategy,
        review_score: ::PullRequestAssign::DEFAULT_SCORE,
        pr_assign_num: ::PullRequestAssign::DEFAULT_SCORE
      }

      if matched_rule.score?
        attrs = attrs.merge(review_score: matched_rule.review_condition)
      else
        attrs = attrs.merge(pr_assign_num: matched_rule.review_condition)
      end

      pull_request.update_columns(attrs)
    end

    def handle_assign_refs(pull_request)
      update_assigners(pull_request)
      update_testers(pull_request)
      update_api_reviewers(pull_request)
    end

    def handle_changes(pull_request)
      update_related_tickets(pull_request)
      pull_request.update_attribute(:updated_at, Time.now)
    end

    def update_assigners(pull_request)
      return unless current_user.can_change_pr_assigner?(pull_request)

      assigner_ids, score_map = format_assignee_info
      return if assigner_ids.nil?

      pull_request.update_assigner(assigner_ids, score_map:)
      pull_request.sync_update_assign_num if pull_request.num_strategy?
      pull_request.sync_update_assign_score if pull_request.score_strategy?
    end

    def update_testers(pull_request)
      return if tester_id.nil?
      return unless current_user.can_change_pr_tester?(pull_request)

      tester_ids = tester_id.to_s.split(',').map(&:to_i)
      pull_request.update_tester(tester_ids)
      pull_request.sync_update_test_num
    end

    def update_api_reviewers(pull_request)
      return if api_reviewer_id.nil?
      return unless current_user.can_change_pr_api_reviewer?(pull_request)

      api_reviewer_ids = api_reviewer_id.to_s.split(',').map(&:to_i)
      pull_request.update_api_reviewer(api_reviewer_ids)
      pull_request.sync_update_api_review_num
    end

    def update_related_tickets(pull_request)
      if related_ticket_id.present?
        ticket_ids = related_ticket_id.to_s.split(',')
        if ticket_ids.present?
          team = repo.team
          tickets = team.present? ? team.tickets : repo.tickets
          ticket_ids = tickets.where(id: ticket_ids).pluck(:id)
          ticket_ids.each do |ticket_id|
            TaskAssignment.find_or_create_by(
              targetable_id: ticket_id,
              targetable_type: 'Ticket',
              assignmentable_id: pull_request.id,
              assignmentable_type: 'PullRequest',
              task_type: 'relatedticket'
            )
          end
        end
      end
    end

    def delete_all_related_ticket_records(pull_request)
      TaskAssignment.where(
        assignmentable_id: pull_request.id,
        assignmentable_type: 'PullRequest',
        task_type: 'relatedticket').delete_all
    end

    def update_pull_request_blocks(pull_request)
      return pull_request.remove_blocking_prs if params[:ref_pull_request_numbers].blank?

      ref_pull_request_numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
      return 'error' if ref_pull_request_numbers.size > PullRequestBlock::MAX_REF_COUNT

      ref_pull_requests = repo.pull_requests.where(iid: ref_pull_request_numbers)
      pull_request.add_blocking_prs(ref_pull_requests)
      pull_request.remove_blocking_prs(ref_pull_requests) if pull_request.save!
    end

    def assignee_id
      params[:assignee_id]
    end

    def tester_id
      params[:tester_id]
    end

    def api_reviewer_id
      params[:api_reviewer_id]
    end

    def related_ticket_id
      params[:related_ticket_id]
    end

    def format_assignee_info
      return [ nil, {} ] if params[:assignee_id].nil? && params[:reviewers].nil?

      user_ids = []
      score_map = {}

      score_proc = ->(score) {
        _score = ::PullRequestAssign::SUPPORT_SCORE.include?(score) ? score : ::PullRequestAssign::REVIEWER_SCORE
        pull_request.score_strategy? ? _score : ::PullRequestAssign::DEFAULT_SCORE
      }

      if params[:reviewers].present?
        params[:reviewers].each do |item|
          user_ids << item[:user_id]
          score_map[item[:user_id]] = score_proc.(item[:score])
        end
      elsif params[:assignee_id].present?
        params[:assignee_id].to_s.split(',').each do |user_id|
          user_ids << user_id.to_i
          score_map[user_id.to_i] = score_proc.(::PullRequestAssign::REVIEWER_SCORE)
        end
      end

      code_owner_assigner_ids = pull_request.code_owner_assigns.pluck(:user_id)
      user_ids = (user_ids + code_owner_assigner_ids).uniq

      [ user_ids, score_map ]
    end
  end
end
