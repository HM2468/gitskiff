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

  def update!
    if @repo.present?
      return true if @repo.visibility_public? && (pull_request_author? || pr_assigner?)

      RepoPolicy.new(@user, @repo).update_pull_request! do
        return true if pull_request_author? || pr_assigner?
        block_given? ? yield : false
      end
    else
      false
    end
  end
  alias :modify_pull_request! :update!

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

  def close!
    if @repo.present?
      return true if @repo.visibility_public? && pull_request_author?

      RepoPolicy.new(@user, @repo).close_pull_request! do
        return true if pull_request_author?

        block_given? ? yield : false
      end
    else
      false
    end
  end

  protected
  def pull_request_author?
    @is_author ||= @user.present? && @pull_request.present? && @pull_request.author_id == @user.id
  end

  def pr_assigner?
    @is_assigner ||= @user.present? && @user.id.in?(@pull_request.assign_sets_with_cache&.map { |arr| arr.second })
  end
end
