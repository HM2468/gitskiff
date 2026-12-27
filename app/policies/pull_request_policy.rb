class PullRequestPolicy < ApplicationPolicy
  attr_reader :user, :pull_request

  def initialize(user, pull_request)
    super
    @user = user
    @pull_request = pull_request
    @repo = pull_request.repo
  end

  def read!
    if @repo.present?
      RepoPolicy.new(@user, @repo).read_pull_request!
    else
      false
    end
  end

  alias :read_pull_request! :read!

  def create_comment!
    return false if user.blank? || @repo.blank?
    RepoPolicy.new(@user, @repo).read_pull_request!
  end

  alias :write_comment! :read!

  # Single edit permission for a PR: repo maintainer and above, or the PR author.
  # Covers the state transitions close/reopen and draft toggling; content editing
  # goes through edit!.
  # Uses the repo access level directly (repo membership + team role level), not the
  # team-wide global_modify_pull_request rule, which would let any team developer edit.
  def update!
    return false if @repo.blank? || @user.blank?
    return false unless @user.can_read_repo?(@repo) # lost access to the repo: no edits at all

    pull_request_author? || RepoPolicy.new(@user, @repo).update_pull_request?
  end

  # Content editing — title, description, labels, reviewers, linked tickets — is
  # for open pull requests only: a closed or merged one is read-only, whatever
  # the viewer's access (its reopen button stays with update!).
  def edit!
    return false unless @pull_request.opened?

    update!
  end

  # Reverting writes a branch and opens a pull request; whether it gets merged
  # is up to that pull request's own review and gates
  def revert!
    return false if @repo.blank? || @user.blank?

    RepoPolicy.new(@user, @repo).push_code!
  end

  def merge!
    case @pull_request.target_branch_protection_state
    when 'readonly'
      false
    when 'protected'
      @pull_request.current_protection_policy&.user_can_merge?(@user) || false
    else
      @repo.present? && RepoPolicy.new(@user, @repo).merge_pull_request!
    end
  end

  alias :accept_pr! :merge!

  protected

  def pull_request_author?
    @is_author ||= @user.present? && @pull_request.present? && @pull_request.author_id == @user.id
  end
end
