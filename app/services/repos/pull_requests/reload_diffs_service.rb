# frozen_string_literal: true

module PullRequests
  class ReloadDiffsService
    attr_reader :pull_request, :current_user_id

    def initialize(pull_request, current_user_id)
      @pull_request = pull_request
      @current_user_id = current_user_id
    end

    def call(log: true, review: true, is_force_push: false, branch_type: 'source_branch_changed')
      pull_request.reload

      return unless pull_request.opened?

      unless pull_request.source && pull_request.target_branch_exists?
        message = "#{pull_request.repo.path_with_namespace}/pulls/#{pull_request.iid} close: source or target branch not exist"
        Gitskiff::AppLogger.info "#{self.class.name}##{__method__}: #{message}"
        return pull_request.update(state_event: 'close')
      end

      begin
        old_st_commits = pull_request.st_commits
        pull_request.reload_code
        new_st_commits = pull_request.st_commits
        messages       = new_st_commits.map { |c| c[:message] } - old_st_commits.map { |c| c[:message] }
        ids            = pull_request.commit_link_ticket_ids(messages) if messages.present?
        ids.uniq.each { |ticket_id| pull_request.add_relate_ticket_by_id(ticket_id) } if ids.present?
      rescue => e
        Rails.logger.error("#{self.class}##{__method__}: #{e.message}")
      end

      pull_request.diff_positions.each do |dp|
        dp.update_position
        dp.save if dp.changed?
      end

      pull_request.update(updated_by_id: current_user_id) if current_user_id != pull_request.updated_by_id

      if log
        target_action_code = is_force_push ? OperateLog::FORCE_PUSH : OperateLog::PUSH
        target_action_code = 'reopened_pr' if branch_type == 'reopen'
        target_action_code = branch_type if branch_type == OperateLog::CHANGE_TARGET_BRANCH_STR
        pull_request.create_operation_log(target_action_code)
      end

      if review
        pull_request.re_check
        pull_request.re_test
        pull_request.reload_assign_status
      end

      after_refresh_source(branch_type)
    end

    def after_refresh_source(branch_type)
      branch_type = 'target_branch_changed' if branch_type == OperateLog::CHANGE_TARGET_BRANCH_STR

      WebHook.execute(:merge_request_hooks, pull_request, action: 'update', action_desc: branch_type)
    end
  end
end
