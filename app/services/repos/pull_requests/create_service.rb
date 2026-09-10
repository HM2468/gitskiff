# frozen_string_literal: true

module Repos
  module PullRequests
    # Creates a new pull request and wires up assigns, code owners, and ticket links.
    #
    # Returns the PullRequest AR object; callers should check pr.errors.empty? or
    # pr.persisted? to determine success.
    #
    # Usage:
    #   pr = Repos::PullRequests::CreateService.new(repo, current_user, params).call
    #   pr.persisted?  # => true on success
    class CreateService < Service::Base
      include PullRequestsHelper

      PERMITTED_PARAMS = %i[
        target_branch source_branch title body label_names
        priority prune_branch close_related_ticket draft
      ].freeze

      def call(async: false)
        pull_request.author                = current_user
        pull_request.updated_by            = current_user
        pull_request.source                = resolve_source_repo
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
            after_create
          end
          pull_request.skip_labels = true
          setup_assigns
          apply_assign_numbers
          sync_assign_counts
          attach_code_owners
          attach_related_tickets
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

      def resolve_source_repo
        if params[:source_repo].present?
          Repo.find_by(id: params[:source_repo])
        elsif (ns = params.delete(:source_repo_namespace)).present?
          ns == repo.namespace.complete_path ? repo : Repo.find_forked_repo_from_namespace(repo, ns)
        else
          repo
        end
      end

      def valid_for_create?
        errors.add(:assignee_id, I18n.t('repos.pull_requests.errors.reviewers_required')) if pull_request.need_check? && params[:assignee_id].blank?
        errors.add(:source_repo,   I18n.t('repos.pull_requests.errors.no_fork_relation')) unless source_repo.can_pull?(target_repo)
        errors.empty?
      end

      def diff_exists?
        return true if pull_request.compare.complete? && !pull_request.compare.same?
        return true if params[:skip_diff] == true

        errors.add(:base, I18n.t('repos.pull_requests.errors.no_diff',
          target: "(#{repo.path_with_name}:#{pull_request.target_branch})",
          source: "(#{source_repo.path_with_name}:#{pull_request.source_branch})"
        ))
        false
      end

      def setup_assigns
        assigners_map = policy_review_members.index_by(&:user_id)
        assigner_ids  = can_choose_assigners? ? params[:assignee_id].to_s.split(',').map(&:to_i) : assigners_map.keys
        score_for     = ->(uid) { protection_policy&.approval_score? ? assigners_map[uid]&.approval_weight.to_i : PrReviewer::DEFAULT_SCORE }

        assigner_ids.uniq.each { |uid| pull_request.add_reviewer(uid, score: score_for.(uid)) }
        pull_request.assigns.find_or_create_by(role: PrReviewer::CREATOR, user_id: current_user.id)
      end

      def apply_assign_numbers
        policy = protection_policy
        strategy = policy&.approval_strategy || 'count'
        snapshot = {
          review_strategy: strategy,
          review_score:    strategy == 'score' ? policy&.required_approval_score.to_i : 0,
          pr_assign_num:   strategy == 'count' ? policy&.required_approval_count.to_i : 0
        }
        snapshot[:pr_assign_num] = params[:pr_assign_num].to_i if can_choose_assigners?
        pull_request.update!(snapshot)
      end

      def sync_assign_counts
        pull_request.sync_update_assign_num(force: false)   if pull_request.pr_assign_num > 0
        pull_request.sync_update_assign_score(force: false) if pull_request.review_score > 0
      end

      def attach_code_owners
        Repos::CodeOwners::AssignService.new(pull_request).call
      end

      def attach_related_tickets
        commit_msgs = pull_request.st_commits.to_a.map { |c| c[:message] }
        ids         = pull_request.commit_link_ticket_ids(commit_msgs)

        if params[:cared_tickets].present?
          scope      = repo.team.present? ? repo.team.tickets : repo.issues
          ticket_ids = scope.where(id: params[:cared_tickets].to_s.split(',')).pluck(:id)
          ids.concat(ticket_ids)
        end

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
        EventBus.publish('pull_request.created', actor: pull_request.author, subject: pull_request, team: pull_request.team)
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

      def can_choose_assigners? = policy_review_members.none?

      def normalise_label_ids(val)
        val.is_a?(Array) ? val : val.split(',')
      end
    end
  end
end
