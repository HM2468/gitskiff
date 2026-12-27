# frozen_string_literal: true

module Repos
  module PullRequests
    # Creates a new pull request and wires up reviewers, code owners, and ticket links.
    #
    # Returns the PullRequest AR object; callers should check pr.errors.empty? or
    # pr.persisted? to determine success.
    #
    # Usage:
    #   pr = Repos::PullRequests::CreateService.new(repo, current_user, params).call
    #   pr.persisted?  # => true on success
    class CreateService < BaseService
      include PullRequestsHelper

      PERMITTED_PARAMS = %i[
        target_branch source_branch title body label_names
        prune_branch close_related_ticket draft
      ].freeze

      # Set by RevertService only, never from request params
      attr_writer :reverted_pull_request

      def call(async: false)
        pull_request.revert_id             = @reverted_pull_request.id if @reverted_pull_request
        pull_request.author                = current_user
        pull_request.updated_by            = current_user
        pull_request.can_be_created        = repos_and_branches_valid? && valid_for_create?
        pull_request.default_none_reviewer = !policy_review_members.exists?
        pull_request.squash_merge_choose   = params[:squash_merge_choose] if params.key?(:squash_merge_choose)

        return error_response(I18n.t('repos.pull_requests.errors.too_many_blocks', max: PrBlock::MAX_REF_COUNT))           if attach_blocking_prs == :limit_exceeded

        if pull_request.can_be_created && diff_exists? && pull_request.save!
          if async
            pull_request.set_auto_create_key
            PullRequest::CreateJob.perform_later(pull_request.id)
          else
            pull_request.fetch_ref!    rescue nil
            pull_request.reload_code   rescue nil
          end
          pull_request.skip_labels = true
          setup_reviewers
          attach_code_owners
          attach_related_tickets
          # Async creation publishes from CreateJob after the refs are fetched
          after_create unless async
        end
        pull_request
      rescue ActiveRecord::RecordInvalid
        pull_request
      end

      private

      def pull_request
        return @pull_request if defined?(@pull_request)

        opts             = params.slice(*PERMITTED_PARAMS)
        opts[:label_ids] = normalise_label_ids(params[:label_ids]) unless params[:label_ids].nil?
        @pull_request    = repo.pull_requests.new(opts)
      end

      def valid_for_create?
        errors.add(:reviewer_ids, I18n.t('repos.pull_requests.errors.reviewers_required')) if pull_request.need_check? && params[:reviewer_ids].blank?
        errors.empty?
      end

      def diff_exists?
        return true if pull_request.compare.complete? && !pull_request.compare.same?
        return true if params[:skip_diff] == true

        errors.add(:base, I18n.t('repos.pull_requests.errors.no_diff',
          target: "(#{repo.path_with_name}:#{pull_request.target_branch})",
          source: "(#{repo.path_with_name}:#{pull_request.source_branch})"
        ))
        false
      end

      def setup_reviewers
        reviewers_map = policy_review_members.index_by(&:user_id)
        reviewer_ids  = can_choose_reviewers? ? params[:reviewer_ids].to_s.split(',').map(&:to_i) : reviewers_map.keys

        # Initial reviewers are notified by pull_request.created
        reviewer_ids.uniq.each { |uid| pull_request.add_reviewer(uid, notify: false) }
      end

      # Code owners are notified by pull_request.created, like initial reviewers
      def attach_code_owners
        Repos::CodeOwners::AssignService.new(pull_request, notify: false).call
      end

      # Tickets chosen in the new-PR form first (only those the author may
      # link, see PullRequest#linkable_tickets), then the link / relate
      # commands in the commit messages; body mentions were linked by the
      # save callback already.
      def attach_related_tickets
        chosen_ids  = Array(params[:related_ticket_ids]).flat_map { |id| id.to_s.split(',') }.map(&:to_i)
        chosen_ids  = pull_request.linkable_tickets(current_user).where(id: chosen_ids).pluck(:id) if chosen_ids.present?
        commit_msgs = pull_request.st_commits.to_a.map { |c| c[:message] }
        ids         = chosen_ids + pull_request.commit_link_ticket_ids(commit_msgs)

        ids.uniq.each { |id| pull_request.add_relate_ticket_by_id(id) }

        if pull_request.related_tickets.present?
          EventBus.publish('pull_request.ticket_updated', actor: pull_request.author, subject: pull_request, team: pull_request.team)
        end
      end

      def attach_blocking_prs
        return unless params[:ref_pull_request_numbers].present?

        numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
        return :limit_exceeded if numbers.size > PrBlock::MAX_REF_COUNT

        prs = repo.pull_requests.where(iid: numbers)
        pull_request.add_blocking_prs(prs)
        nil
      end

      def after_create
        EventBus.publish('pull_request.created', actor: pull_request.author, subject: pull_request, team: pull_request.team,
                                                metadata: { head_sha: pull_request.head_sha })
      end

      def error_response(msg)
        error(msg)
      end

      def policy_review_members
        @policy_review_members ||= begin
          policy = protection_policy
          return BranchProtectionPolicyMember.none if policy.blank?
          policy.members.where(permission_type: %w[reviewer maintainer])
        end
      end

      def protection_policy
        @protection_policy ||= BranchProtectionPolicy.resolve_for(repo, pull_request.target_branch)
      end

      def can_choose_reviewers? = policy_review_members.none?

      def normalise_label_ids(val)
        val.is_a?(Array) ? val : val.split(',')
      end
    end
  end
end
