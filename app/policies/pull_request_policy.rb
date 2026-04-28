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
      if @repo.pr_visible_to_master? && @pull_request.opened?
        return false if !update!
      end
      RepoPolicy.new(@user, @repo).read_pull_request!
    else
      false
    end
  end

  alias :read_pull_request! :read!

  def create_note!
    return false if user.blank? || @repo.blank?
    if @repo.pr_visible_to_master? && @pull_request.opened?
      team = @repo.team
      if team.present?
        return false if !update! && !TeamPolicy.new(@user, team).read_pull_request!
      else
        return false if !update!
      end
    end

    RepoPolicy.new(@user, @repo).read_pull_request!
  end

  alias :write_note! :read!

  def update!
    if @repo.present?
      return true if @repo.visibility_public? && (pull_request_author? || pull_request_assigner?)

      RepoPolicy.new(@user, @repo).update_pull_request! do
        return true if pull_request_author? || pull_request_assigner?
        block_given? ? yield : false
      end
    else
      false
    end
  end
  alias :modify_pull_request! :update!

  # def destroy!
  #   if @repo.present?
  #     RepoPolicy.new(@user, @repo).read_pull_request!&& pull_request_author?
  #   else
  #     false
  #   end
  # end
  # alias :delete_pull_request! :destroy!

  def merge!
    # FEAT feat-add-protection-rules
    target_protected_branch = @pull_request.target_repo.fetch_protected_branch_by_name(@pull_request.target_branch)
    if target_protected_branch&.is_readonly?
      false
    elsif target_protected_branch&.protected?
      target_protected_branch.really_protected_allow_merge?(@user)
    else
      return RepoPolicy.new(@user, @repo).merge_pull_request! if @repo.present?
      false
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

  def pull_request_assigner?
    @is_assigner ||= @user.present? && @user.id.in?(@pull_request.assign_sets_with_cache&.map { |arr| arr.second })
  end
end
