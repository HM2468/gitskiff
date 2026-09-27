class PullRequestPolicy < ApplicationPolicy
  attr_reader :user, :pull_request
  per_interrupt :is_admin!, true, except: [ :destroy!, :delete_pull_request! ]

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

  # Single edit permission for a PR: repo admin and above, or the PR author.
  # Covers editing title/description, labels, reviewers, close/reopen and draft toggling.
  def update!
    return false if @repo.blank?
    return true if pull_request_author?

    RepoPolicy.new(@user, @repo).update_pull_request!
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
