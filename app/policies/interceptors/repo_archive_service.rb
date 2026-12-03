# frozen_string_literal: true

module Interceptors
  class RepoArchiveService
    REPO_WRITE_ACTIONS = %w[
      release_update! write_release!
      initial_readme!
      operate_tag! operate_branch! create_branch!
      update_pull_request! modify_pull_request!
      create_pull_request! write_pull_request!
      merge_pull_request! accept_pr! close_pull_request!
      write_wiki! update_wiki! destroy_wiki! admin_wiki!
      create_issue! create_ticket! update_issue! update_ticket!
      destroy_issue! destroy_ticket! create_comment! destroy_comment!
      clear!
    ].freeze

    ISSUE_WRITE_ACTIONS = %w[
      create_comment! update! update_main! destroy!
      modify_ticket! modify_ticket_main! delete_ticket!
    ].freeze
    CHILD_WRITE_ACTIONS = %w[create! update! edit! destroy! merge! accept_pr! close!].freeze

    def initialize(record, action)
      @record = record
      @action = action.to_s
      @repo = archived_scope_repo(record)
    end

    def intercept!
      return unless @repo&.archived?
      return unless blocked_action?

      raise Pundit::InterceptorError, 'Operation cannot be performed on an archived repository'
    end

    private

    # A ticket bound to a repository — a personal repository's issues, a team
    # ticket linked to one — is read-only with an archived repository, its
    # comments too; a team ticket without a repository is the team's and
    # archiving freezes nothing of it
    def archived_scope_repo(record)
      return record if record.is_a?(Repo)
      return record.in_repo? ? record.repo : nil if record.is_a?(Ticket)
      if record.is_a?(Comment) && record.target.is_a?(Ticket)
        return record.target.in_repo? ? record.target.repo : nil
      end

      record.try(:repo)
    end

    def blocked_action?
      case @record
      when Repo
        REPO_WRITE_ACTIONS.include?(@action)
      when Ticket
        ISSUE_WRITE_ACTIONS.include?(@action)
      when Comment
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
