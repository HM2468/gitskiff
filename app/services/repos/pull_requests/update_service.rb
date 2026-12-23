# frozen_string_literal: true

module Repos
  module PullRequests
    # Updates pull request attributes: title, body, labels, reviewers,
    # target branch, draft state, merge options, linked tickets, and blocking
    # PR dependencies. `related_ticket_ids` is the full set of linked ticket
    # ids (array or comma-separated): ids missing from it are unlinked.
    #
    # Usage:
    #   result = Repos::PullRequests::UpdateService.new(repo, current_user, params).call(pull_request)
    #   result.success?  # => true / false
    class UpdateService < BaseService
      PERMITTED_PARAMS = %i[
        title body label_names state_event
        prune_branch close_related_ticket
      ].freeze
      # The events a caller may name in state_event. Merging is the merge
      # action's job, never a side effect of an update.
      STATE_EVENTS = %i[close reopen].freeze

      def call(pull_request)
        @pull_request = pull_request

        return error(I18n.t('errors.bad_request'))     unless params.is_a?(Hash)
        return error(I18n.t('errors.forbidden'))       unless can?(current_user, :update, pull_request)

        attrs = build_attrs
        # a string, whatever the caller passed (ReopenService names a symbol)
        state_event = attrs.delete(:state_event).presence&.to_s
        # fire! returns false without a word on an unknown event or a move the
        # current state does not allow, and the update would report success
        # with the state unchanged
        if state_event.present? && !fireable?(pull_request, state_event.to_sym)
          return error(I18n.t('repos.pull_requests.errors.invalid_state_event'))
        end

        apply_squash_option
        handle_target_branch_change

        PullRequest.transaction do
          pull_request.updated_by_id = current_user.id
          update_reviewers(pull_request)
          # check_state is refreshed by the save callback (sync_check_state)

          if params.key?('ref_pull_request_numbers') && update_blocking_prs(pull_request) == :limit_exceeded
            return error(I18n.t('repos.pull_requests.errors.too_many_blocks', max: PrBlock::MAX_REF_COUNT))
          end

          pull_request.update!(attrs)
          # state_event is an AASM event name (close / reopen), not a column.
          pull_request.aasm.fire!(state_event.to_sym) if state_event
        end

        sync_related_tickets(pull_request)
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

      # state_event must be one of STATE_EVENTS and a move the pull request
      # allows from its current state (AASM's may_<event>?)
      def fireable?(pull_request, event)
        STATE_EVENTS.include?(event) && pull_request.public_send("may_#{event}?")
      end

      def build_attrs
        attrs = params.slice(*PERMITTED_PARAMS)
        attrs[:label_ids] = normalise_label_ids(params[:label_ids]) unless params[:label_ids].nil?
        # Merged PRs can only update cosmetic fields.
        attrs = attrs.slice(:title, :body, :label_ids, :label_names) if pull_request.merged?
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
        sync_reviewers_for_target_branch_change(pull_request, new_branch)
        Repos::CodeOwners::CheckService.new(pull_request).call
      end

      def sync_reviewers_for_target_branch_change(pull_request, target_branch)
        policy = BranchProtectionPolicy.resolve_for(pull_request.repo, target_branch)
        return unless policy.present?

        current_members = pull_request.pr_reviewers.index_by(&:user_id)
        new_members     = policy.members.where(permission_type: %w[reviewer maintainer]).index_by(&:user_id)

        delete_ids = current_members.keys - new_members.keys
        create_ids = new_members.keys - current_members.keys

        pull_request.remove_reviewers(delete_ids, force_remove_code_owner: true)
        create_ids.each { |uid| pull_request.add_reviewer(uid) }
      end

      def update_reviewers(pull_request)
        return unless current_user.can_change_pr_reviewer?(pull_request)

        user_ids = format_reviewer_params
        return if user_ids.nil?

        pull_request.sync_reviewers(user_ids)
      end


      # Explicit ticket links (sidebar / API): the full set of linked ids.
      # Merged pull requests keep the links they were merged with.
      def sync_related_tickets(pull_request)
        return unless params.key?(:related_ticket_ids)
        return if pull_request.merged?

        ticket_ids = Array(params[:related_ticket_ids]).flat_map { |id| id.to_s.split(',') }.map(&:to_i).reject(&:zero?)
        pull_request.sync_related_tickets(ticket_ids)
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
        return nil if params[:reviewer_ids].nil? && params[:reviewers].nil?

        user_ids = if params[:reviewers].present?
                     params[:reviewers].map { |r| r[:user_id] }
                   else
                     params[:reviewer_ids].to_s.split(',').map(&:to_i)
                   end

        code_owner_ids = pull_request.code_owner_pr_reviewers.pluck(:user_id)
        (user_ids + code_owner_ids).uniq
      end

      def normalise_label_ids(val)
        val.is_a?(Array) ? val : val.split(',')
      end
    end
  end
end
