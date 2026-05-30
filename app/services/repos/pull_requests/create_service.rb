module PullRequests
  class CreateService < ::PullRequests::BaseService
    include PullRequestsHelper

    def assign_num_params
      params.slice(
        :pr_assign_num,
        :pr_api_review_num,
        :pr_test_num
      )
    end

    def pull_request_params
      [
        :target_branch,
        :source_branch,
        :title,
        :body,
        :milestone_id,
        :label_names,
        :priority,
        :prune_branch,
        :close_related_ticket,
        :draft
      ]
    end

    def pull_request
      return @pull_request if defined?(@pull_request)
      opts             = params.slice(*pull_request_params)
      opts[:label_ids] = params[:label_ids].is_a?(Array) ? params[:label_ids] : params[:label_ids].split(',') unless params[:label_ids].nil?
      @pull_request    = repo.pull_requests.new(opts)
    end

    def call(async: false)
      pull_request.author                = current_user
      pull_request.updated_by            = current_user
      pull_request.source             = find_source_repo
      pull_request.can_be_created        = repos_and_branches_valid? && pull_request_valid?
      pull_request.default_none_reviewer = !default_assigns.assigners.exists?
      pull_request.default_none_tester   = !default_assigns.testers.exists?
      if params.has_key?(:squash_merge_choose)
        pull_request.squash_merge_choose = params[:squash_merge_choose]
      end
      return error(('Pull Request dependencies support up to %{max_ref_count}. If you need more, please provide feedback in the feedback repository.' % {\
                          max_ref_count: PullRequestBlock::MAX_REF_COUNT })) if create_pull_request_blocks == 'error'

      if pull_request.can_be_created && different? && pull_request.save!
        if async
          pull_request.set_auto_create_key
          CreatePullRequestWorker.perform_async(pull_request.id)
        else
          pull_request.fetch_ref! rescue nil
          pull_request.reload_code rescue nil
          after_create
        end
        pull_request.skip_labels = true
        create_assigns
        update_assign_number
        check_pr_assign_num
        create_code_owner_assigns
        related_tickets
      end
      pull_request
    rescue ActiveRecord::RecordInvalid
      pull_request
    end

    private

    def update_assign_number
      snapshot_info = {
        review_strategy: current_review_rule.strategy,
        review_score: current_review_rule.score? ? current_review_rule.review_condition : 0,
        pr_assign_num: current_review_rule.num? ? current_review_rule.review_condition : 0,
        pr_test_num: current_review_rule.test_condition,
        pr_api_review_num: current_review_rule.api_review_condition
      }

      if can_change_pr_assigner_for_new?
        snapshot_info[:pr_assign_num] = assign_num_params[:pr_assign_num].to_i
      end

      if can_change_pr_tester_for_new?
        snapshot_info[:pr_test_num] = assign_num_params[:pr_test_num].to_i
      end

      if can_change_pr_api_reviewer_for_new?
        snapshot_info[:pr_api_review_num] = assign_num_params[:pr_api_review_num].to_i
      end

      pull_request.update!(snapshot_info)
    end

    def check_pr_assign_num
      pull_request.sync_update_assign_num(force: false) if pull_request.pr_assign_num > 0
      pull_request.sync_update_assign_score(force: false) if pull_request.review_score > 0
      pull_request.sync_update_test_num(force: false) if pull_request.pr_test_num > 0
      pull_request.sync_update_api_review_num(force: false) if pull_request.pr_api_review_num > 0
    end

    def find_source_repo
      if params[:source_repo].present?
        Repo.find_by(id: params[:source_repo])
      elsif (source_repo_namespace = params.delete(:source_repo_namespace)).present?
        if source_repo_namespace == repo.namespace.complete_path
          repo
        else
          Repo.find_forked_repo_from_namespace(repo, source_repo_namespace)
        end
      else
        repo
      end
    end

    def create_assigns
      assigner_ids = params[:assignee_id].to_s.split(',').map(&:to_i)
      tester_ids       = params[:tester_id].to_s.split(',').map(&:to_i)
      api_reviewer_ids = params[:api_reviewer_id].to_s.split(',').map(&:to_i)

      assigners_map = default_assigns.assigners.index_by(&:user_id)

      if !can_change_pr_assigner_for_new?
        assigner_ids = assigners_map.keys
      end

      if !can_change_pr_tester_for_new?
        tester_ids = default_assigns.testers.pluck(:user_id)
      end

      if !can_change_pr_api_reviewer_for_new?
        api_reviewer_ids = default_assigns.api_reviewers.pluck(:user_id)
      end

      score_proc = ->(user_id) {
        current_review_rule.score? ? assigners_map[user_id]&.score.to_i : ::PullRequestAssign::DEFAULT_SCORE
      }

      assigner_ids.uniq.each { |user_id| pull_request.add_assigner(user_id, score: score_proc.(user_id)) }
      tester_ids.uniq.each { |user_id| pull_request.add_tester(user_id) }
      api_reviewer_ids.uniq.each { |user_id| pull_request.add_api_reviewer(user_id) }

      pull_request.assigns.find_or_create_by(assign_type: 'create', user_id: current_user.id)
    end

    def create_code_owner_assigns
      Repos::CodeOwners::AssignService.new(pull_request).call
    end

    def pull_request_valid?
      errors.add(:assignee_id, 'Must select reviewers') if pull_request.need_check? && params[:assignee_id].blank?
      errors.add(:tester_id, 'Must select testers') if pull_request.need_test? && params[:tester_id].blank?
      errors.add(:api_reviewer_id, 'Must select API reviewer') if pull_request.need_api_review? && params[:api_reviewer_id].blank?
      errors.add(:source_repo, 'Source repository and target repository have no inheritance relationship') unless source_repo.can_pull?(target_repo)
      errors.empty?
    end

    def different?
      return true if pull_request.compare.complete? && !pull_request.compare.same?
      return true if params[:skip_diff] == true
      errors.add(:base, ('There are no differences between the target branch %{target_branch} and the source branch %{source_branch}' % {
        target_branch: "(#{repo.path_with_name}:#{pull_request.target_branch})",
        source_branch: "(#{source_repo.path_with_name}:#{pull_request.source_branch})" }))

      false
    end

    def after_create
      WebHook.execute(:merge_request_hooks, pull_request, action: 'open')
    end

    def related_tickets
      messages = pull_request.st_commits.to_a.map { |commit| commit[:message] }
      ids      = pull_request.commit_link_ticket_ids(messages)
      if params[:cared_tickets].present?
        ticket_ids = params[:cared_tickets].to_s.split(',')
        if ticket_ids.present?
          team = repo.team
          tickets     = team.present? ? team.tickets : repo.tickets
          ticket_ids  = tickets.where(id: ticket_ids).pluck(:id)
          ids.concat(ticket_ids) if ticket_ids.present?
        end
      end
      ids.uniq.each { |ticket_id| pull_request.add_relate_ticket_by_id(ticket_id) }
      if pull_request.related_tickets.present?
        WebHook.execute(:merge_request_hooks, pull_request, action: 'update', action_desc: 'update_link_ticket')
      end
    end

    def create_pull_request_blocks
      return if params[:ref_pull_request_numbers].blank?

      ref_pull_request_numbers = params[:ref_pull_request_numbers].gsub(' ', '').split(',')
      return 'error' if ref_pull_request_numbers.size > PullRequestBlock::MAX_REF_COUNT

      ref_pull_requests = repo.pull_requests.where(iid: ref_pull_request_numbers)
      pull_request.add_blocking_prs(ref_pull_requests)
    end

    def default_assigns
      @default_assigns ||= current_review_rule.repo_pr_assigns
    end

    def can_change_pr_assigner_for_new?
      default_assigns.assigners.count.zero?
    end

    def can_change_pr_tester_for_new?
      default_assigns.testers.count.zero?
    end

    def can_change_pr_api_reviewer_for_new?
      default_assigns.api_reviewers.count.zero?
    end

    def current_review_rule
      @current_review_rule ||= ::Repos::ReviewRules::MatchService.new(repo, pull_request.target_branch).call
    end
  end
end
