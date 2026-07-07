# frozen_string_literal: true

module Interceptors
  class RepoArchiveService
    REPO_WRITE_ACTIONS = %w[
      release_update! write_release!
      push_code_to_protected_branches! initial_readme!
      operate_tag! operate_branch! create_branch!
      update_pull_request! modify_pull_request!
      create_pull_request! write_pull_request!
      merge_pull_request! accept_pr! close_pull_request!
      write_wiki! destroy_wiki! admin_wiki!
      create_issue! create_ticket! update_issue! update_ticket!
      destroy_issue! destroy_ticket! create_note! destroy_note!
      gc! transfer! clear! change_namespace!
    ].freeze

    ISSUE_WRITE_ACTIONS = %w[
      create_note! update! update_main! destroy!
      modify_ticket! modify_ticket_main! delete_ticket!
    ].freeze
    CHILD_WRITE_ACTIONS = %w[create! update! destroy! merge! close!].freeze

    def initialize(record, action)
      @record = record
      @action = action.to_s
      @repo = record.is_a?(Repo) ? record : record.try(:repo)
    end

    def intercept!
      return unless @repo&.archived?
      return unless blocked_action?

      raise Pundit::InterceptorError, 'Operation cannot be performed on an archived repository'
    end

    private

    def blocked_action?
      case @record
      when Repo
        REPO_WRITE_ACTIONS.include?(@action)
      when Ticket
        ISSUE_WRITE_ACTIONS.include?(@action)
      when Note
        %w[update! destroy!].include?(@action)
      when PullRequest, WikiSpace, BranchProtectionPolicy
        CHILD_WRITE_ACTIONS.include?(@action)
      when ReadonlyItem, DeployKey, BranchProtectionPolicyMember, WebHook
        CHILD_WRITE_ACTIONS.include?(@action)
      else
        false
      end
    end
  end
end
