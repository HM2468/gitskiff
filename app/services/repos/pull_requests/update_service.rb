# frozen_string_literal: true

module Repos
  module PullRequests
    # Updates pull request attributes: title, body, labels, assignees,
    # target branch, draft state, merge options, and blocking PR dependencies.
    #
    # Usage:
    #   result = Repos::PullRequests::UpdateService.new(repo, current_user, params).call(pull_request)
    #   result.success?  # => true / false
    class UpdateService < BaseService
      PERMITTED_PARAMS = %i[
        title body label_names priority state_event
        prune_branch close_related_ticket
        pr_assign_num review_score
      ].freeze

      def call(pull_request)
        @pull_request = pull_request

        return error(I18n.t('errors.bad_request'))     unless params.is_a?(Hash)
        return error(I18n.t('errors.forbidden'))       unless can?(current_user, :modify_pull_request, pull_request)

        attrs = build_attrs
        state_event = attrs.delete(:state_event).presence
        apply_squash_option
        handle_target_branch_change

        PullRequest.transaction do
          pull_request.updated_by_id = current_user.id
          update_assignees(pull_request)
          attrs[:check_state] = pull_request.current_check_state

          if params.key?('ref_pull_request_numbers') && update_blocking_prs(pull_request) == :limit_exceeded
            return error(I18n.t('repos.pull_requests.errors.too_many_blocks', max: PrBlock::MAX_REF_COUNT))
          end

          pull_request.update!(attrs)
          # state_event is an AASM event name (close / reopen), not a column.
          pull_request.aasm.fire!(state_event.to_sym) if state_event
        end

        update_related_tickets(pull_request) if params[:state_event] != 'close'
        pull_request.update_attribute(:updated_at, Time.current)
        success(payload: { pull_request: })
      rescue ActiveRecord::RecordInvalid => ex
        error(ex.message)
      rescue PrReviewer::ForbiddenCancelCodeOwnerReviewer
        error(I18n.t('repos.pull_requests.errors.cannot_cancel_code_owner'))
      rescue Service::ValidationError => ex
        error(ex.message)
      end

      private

      def build_attrs
        attrs = params.slice(*PERMITTED_PARAMS)
        attrs[:label_ids] = normalise_label_ids(params[:label_ids]) unless params[:label_ids].nil?
        # Merged PRs can only update cosmetic fields.
        attrs = attrs.slice(:title, :body, :label_ids, :label_names, :priority) if pull_request.merged?
        attrs.delete(:pr_assign_num) unless current_user.can_change_pr_assigner?(pull_request) && pull_request.num_strategy?
        attrs.delete(:review_score)  unless current_user.can_change_pr_assigner?(pull_request) && pull_request.score_strategy?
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
        policy = BranchProtectionPolicy.resolve_for(pull_request.repo, target_branch)
        return unless policy.present?

        new_strategy    = policy.approval_strategy
        current_members = pull_request.assigns.reviewers.index_by(&:user_id)
        new_members     = policy.members.where(permission_type: %w[reviewer maintainer]).index_by(&:user_id)

        if new_strategy != pull_request.review_strategy
          delete_ids = current_members.keys
          create_ids = new_members.keys
        else
          delete_ids = current_members.keys - new_members.keys
          create_ids = new_members.keys - current_members.keys
          (current_members.keys & new_members.keys).each do |uid|
            if current_members[uid].score != new_members[uid].approval_weight.to_i
              delete_ids << uid
              create_ids << uid
            end
          end
        end

        pull_request.remove_reviewers(delete_ids, force_remove_code_owner: true)
        create_ids.each { |uid| pull_request.add_reviewer(uid, score: new_members[uid].approval_weight.to_i) }

        pull_request.update_columns(
          review_strategy: new_strategy,
          review_score:    new_strategy == 'score' ? policy.required_approval_score : PrReviewer::DEFAULT_SCORE,
          pr_assign_num:   new_strategy == 'count' ? policy.required_approval_count : PrReviewer::DEFAULT_SCORE
        )
      end

      def update_assignees(pull_request)
        return unless current_user.can_change_pr_assigner?(pull_request)

        user_ids, score_map = format_reviewer_params
        return if user_ids.nil?

        pull_request.sync_reviewers(user_ids, score_map:)
        pull_request.sync_update_assign_num   if pull_request.num_strategy?
        pull_request.sync_update_assign_score if pull_request.score_strategy?
      end


      def update_related_tickets(pull_request)
        ticket_ids = params[:related_ticket_id].to_s.split(',')
        return if ticket_ids.blank?

        scope = repo.team.present? ? repo.team.tickets : repo.issues
        scope.where(id: ticket_ids).pluck(:id).each do |ticket_id|
          TicketLink.find_or_create_by(
            ticket_id:   pull_request.id,
            target_id:   ticket_id,
            source_type: TicketLink::SOURCE_PULL_REQUEST
          ) do |link|
            link.ref_type  = TicketLink::NORMAL
            link.author_id = pull_request.updated_by_id
          end
        end
      end

      def update_blocking_prs(pull_request)
        return pull_request.remove_blocking_prs if params[:ref_pull_request_numbers].blank?

        numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
        return :limit_exceeded if numbers.size > PrBlock::MAX_REF_COUNT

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
          v = PrReviewer::SUPPORT_SCORE.include?(s) ? s : PrReviewer::REVIEWER_SCORE
          pull_request.score_strategy? ? v : PrReviewer::DEFAULT_SCORE
        }

        if params[:reviewers].present?
          params[:reviewers].each { |r| user_ids << r[:user_id]; score_map[r[:user_id]] = score_for.(r[:score]) }
        elsif params[:assignee_id].present?
          params[:assignee_id].to_s.split(',').each { |uid| user_ids << uid.to_i; score_map[uid.to_i] = score_for.(PrReviewer::REVIEWER_SCORE) }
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
