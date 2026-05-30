# frozen_string_literal: true

module Repos
  module PullRequests
    # Creates a new pull request and wires up assigns, code owners, and ticket links.
    #
    # Returns the PullRequest AR object; callers should check pr.errors.empty? or
    # pr.persisted? to determine success (legacy pattern kept for controller compat).
    #
    # Usage:
    #   pr = Repos::PullRequests::CreateService.new(repo, current_user, params).call
    #   pr.persisted?  # => true on success
    class CreateService < Service::Base
      include PullRequestsHelper

      PERMITTED_PARAMS = %i[
        target_branch source_branch title body milestone_id label_names
        priority prune_branch close_related_ticket draft
      ].freeze

      def call(async: false)
        pull_request.author                = current_user
        pull_request.updated_by            = current_user
        pull_request.source                = resolve_source_repo
        pull_request.can_be_created        = repos_and_branches_valid? && valid_for_create?
        pull_request.default_none_reviewer = !default_assigns.assigners.exists?
        pull_request.default_none_tester   = !default_assigns.testers.exists?
        pull_request.squash_merge_choose   = params[:squash_merge_choose] if params.key?(:squash_merge_choose)

        return error_response(I18n.t('repos.pull_requests.errors.too_many_blocks', max: PullRequestBlock::MAX_REF_COUNT))           if attach_blocking_prs == :limit_exceeded

        if pull_request.can_be_created && diff_exists? && pull_request.save!
          if async
            pull_request.set_auto_create_key
            CreatePullRequestWorker.perform_async(pull_request.id)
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
        errors.add(:assignee_id,   I18n.t('repos.pull_requests.errors.reviewers_required'))  if pull_request.need_check? && params[:assignee_id].blank?
        errors.add(:tester_id,     I18n.t('repos.pull_requests.errors.testers_required'))    if pull_request.need_test? && params[:tester_id].blank?
        errors.add(:api_reviewer_id, I18n.t('repos.pull_requests.errors.api_reviewers_required')) if pull_request.need_api_review? && params[:api_reviewer_id].blank?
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
        assigner_ids     = params[:assignee_id].to_s.split(',').map(&:to_i)
        tester_ids       = params[:tester_id].to_s.split(',').map(&:to_i)
        api_reviewer_ids = params[:api_reviewer_id].to_s.split(',').map(&:to_i)

        assigners_map = default_assigns.assigners.index_by(&:user_id)

        assigner_ids     = assigners_map.keys        unless can_choose_assigners?
        tester_ids       = default_assigns.testers.pluck(:user_id)    unless can_choose_testers?
        api_reviewer_ids = default_assigns.api_reviewers.pluck(:user_id) unless can_choose_api_reviewers?

        score_for = ->(uid) { review_rule.score? ? assigners_map[uid]&.score.to_i : PullRequestAssign::DEFAULT_SCORE }

        assigner_ids.uniq.each     { |uid| pull_request.add_assigner(uid, score: score_for.(uid)) }
        tester_ids.uniq.each       { |uid| pull_request.add_tester(uid) }
        api_reviewer_ids.uniq.each { |uid| pull_request.add_api_reviewer(uid) }
        pull_request.assigns.find_or_create_by(assign_type: 'create', user_id: current_user.id)
      end

      def apply_assign_numbers
        snapshot = {
          review_strategy:  review_rule.strategy,
          review_score:     review_rule.score? ? review_rule.review_condition : 0,
          pr_assign_num:    review_rule.num? ? review_rule.review_condition : 0,
          pr_test_num:      review_rule.test_condition,
          pr_api_review_num: review_rule.api_review_condition
        }
        snapshot[:pr_assign_num]     = params[:pr_assign_num].to_i    if can_choose_assigners?
        snapshot[:pr_test_num]       = params[:pr_test_num].to_i      if can_choose_testers?
        snapshot[:pr_api_review_num] = params[:pr_api_review_num].to_i if can_choose_api_reviewers?
        pull_request.update!(snapshot)
      end

      def sync_assign_counts
        pull_request.sync_update_assign_num(force: false)   if pull_request.pr_assign_num > 0
        pull_request.sync_update_assign_score(force: false) if pull_request.review_score > 0
        pull_request.sync_update_test_num(force: false)     if pull_request.pr_test_num > 0
        pull_request.sync_update_api_review_num(force: false) if pull_request.pr_api_review_num > 0
      end

      def attach_code_owners
        Repos::CodeOwners::AssignService.new(pull_request).call
      end

      def attach_related_tickets
        commit_msgs = pull_request.st_commits.to_a.map { |c| c[:message] }
        ids         = pull_request.commit_link_ticket_ids(commit_msgs)

        if params[:cared_tickets].present?
          scope      = repo.team.present? ? repo.team.tickets : repo.tickets
          ticket_ids = scope.where(id: params[:cared_tickets].to_s.split(',')).pluck(:id)
          ids.concat(ticket_ids)
        end

        ids.uniq.each { |id| pull_request.add_relate_ticket_by_id(id) }

        if pull_request.related_tickets.present?
          WebHook.execute(:merge_request_hooks, pull_request, action: 'update', action_desc: 'update_link_ticket')
        end
      end

      def attach_blocking_prs
        return unless params[:ref_pull_request_numbers].present?

        numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
        return :limit_exceeded if numbers.size > PullRequestBlock::MAX_REF_COUNT

        prs = repo.pull_requests.where(iid: numbers)
        pull_request.add_blocking_prs(prs)
        nil
      end

      def after_create
        WebHook.execute(:merge_request_hooks, pull_request, action: 'open')
      end

      def error_response(msg)
        error(msg)
      end

      def default_assigns
        @default_assigns ||= review_rule.repo_pr_assigns
      end

      def review_rule
        @review_rule ||= Repos::ReviewRules::MatchService.new(repo, pull_request.target_branch).call
      end

      def can_choose_assigners?    = default_assigns.assigners.count.zero?
      def can_choose_testers?      = default_assigns.testers.count.zero?
      def can_choose_api_reviewers? = default_assigns.api_reviewers.count.zero?

      def normalise_label_ids(val)
        val.is_a?(Array) ? val : val.split(',')
      end
    end
  end
end
