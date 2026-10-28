class RepoPolicy < ApplicationPolicy
  per_interrupt :is_admin!, true, except: [ :is_team_member!, :push_code!, :merge_pull_request! ]
  attr_reader :user, :repo

  include RepoConcerns::Issue
  include RepoConcerns::PullRequest
  include RepoConcerns::Doc

  def initialize(user, repo)
    super
    @user = user
    @repo = repo
    @team = repo.team if repo.try(:team_scoped?)
  end

  def quit!
    return false unless @user

    !setting! && is_repo_member_not_admin?
  end

  def read!
    return true if @repo.visibility_public?

    team_gate!(:read_repo!, @repo.visibility) { repo_reporter? || repo_admin? }
  end

  alias :read_repo! :read!
  alias :read_comment! :read!

  def create_comment!
    return false unless @user.kind_of?(User)
    read!
  end

  alias :write_comment! :create_comment!

  def destroy_comment!
    destroy_access = -> { (repo_admin? || repo_master?) || (block_given? ? yield : false) }
    return true if @repo.visibility_public? && destroy_access.call


    team_gate!(:setting_repo!) { destroy_access.call }
  end

  alias :delete_comment! :destroy_comment!

  def admin!
    admin = -> { repo_admin? || repo_master? }
    return true if @repo.visibility_public? && admin.call


    team_gate!(:admin_repo!, @repo.visibility) { admin.call }
  end

  alias :admin_repo! :admin!

  def download_code!
    user_block?
    return true if @repo.visibility_public?


    team_gate!(:read_repo!, @repo.visibility) { repo_admin? || repo_viewer? }
  end

  def manage!
    repo_admin? || repo_master?
  end

  def manage_readonly_pull_request!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  def manage_readonly_ticket!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  def release_update!
    is_can_release = -> { repo_admin? || repo_developer? }
    return true if @repo.visibility_public? && is_can_release.call


    team_gate!(:setting_repo!, @repo.visibility) { is_can_release.call }
  end

  alias :write_release! :release_update!

  def destroy!
    if team_namespace?
      Pundit.policy(@user, @team).destroy_repo! do
        return true if repo_admin? || repo_creator?
        block_given? ? yield : false
      end
    else
      return true if repo_admin?
      block_given? ? yield : false
    end
  end

  alias :remove_repo! :destroy!

  def rename_repo!
    repo_block!
    destroy!
  end

  def change_namespace!
    destroy!
  end

  def setting!
    base_setting!
  end

  alias :admin_wiki!        :setting!
  alias :admin_team_member! :setting!

  # Repo settings sub-pages with their own team bits (webhook_repo /
  # deploy_key_repo / lfs_repo). Locally they follow the same maintainer /
  # admin check as #setting!.
  def webhook!
    setting_page!(:webhook_repo!)
  end

  def deploy_key!
    setting_page!(:deploy_key_repo!)
  end

  def lfs!
    setting_page!(:lfs_repo!)
  end

  # Any settings page is reachable (shows the repo settings entry).
  def any_setting!
    setting! || webhook! || deploy_key! || lfs!
  end

  def push_code!
    return false if @repo.archived?
    return true if @repo.visibility_public? && (repo_developer? || repo_admin?)


    team_gate!(:push_repo!, @repo.visibility) { repo_developer? || repo_admin? }
  end

  alias :scan_code! :push_code!

  # Visibility changes are reserved for the repo owner (and super admins via
  # per_interrupt) — no team role bit grants this anymore.
  def open_source!
    repo_admin?
  end

  def read_team_member!
    return true if @repo.visibility_public?

    team_gate!(:read_repo!, @repo.visibility) { repo_reporter? || repo_admin? }
  end

  def is_team_member!
    return true if @repo.visibility_public? && repo_reporter?
    return false if @user.present? && @user.super_admin? && !@user.can_read_repo?(@repo)


    team_gate!(:global_setting_repo!, nil) { repo_reporter? || repo_admin? }
  end

  def create_branch!
    push_code! && !in_fetch
  end

  protected

  # Personal repos evaluate the block (the repo access level) directly. Team
  # repos ask TeamPolicy for team members; whoever holds an explicit
  # repo_members grant — an outside collaborator, or a member granted more
  # than their role — also acts by the granted repo role, i.e. the block.
  # A member locked by the team gets nothing, grant or not.
  #
  # Pass visibility explicitly when the team method accepts it; omit or pass
  # nil to call the team method with no positional argument.
  #
  # Usage:
  #   team_gate!(:read_repo!, @repo.visibility) { repo_reporter? }
  #   team_gate!(:push_repo!, @repo.visibility) { repo_developer? }
  def team_gate!(team_method, visibility = :_default, &local_check)
    return local_check.call unless team_namespace?
    return false if locked_team_member?
    return true if team_member? && team_allows?(team_method, visibility, &local_check)

    repo_grant? && local_check.call
  end

  def team_allows?(team_method, visibility, &local_check)
    policy = Pundit.policy(@user, @team)
    if visibility == :_default
      policy.public_send(team_method, @repo.visibility, &local_check)
    elsif visibility.nil?
      policy.public_send(team_method, &local_check)
    else
      policy.public_send(team_method, visibility, &local_check)
    end
  end

  # The repo access level (team role, explicit grant, ownership); a member
  # locked by the team has none
  def access_at_least?(level)
    return false unless @user.is_a?(User)
    return false if locked_team_member?

    @user.repo_access_level(@repo) >= level
  end

  def team_member?
    @user.is_a?(User) && @user.team_member(@team).present?
  end

  def locked_team_member?
    team_namespace? && @user.is_a?(User) && @user.team_member(@team)&.active? == false
  end

  def repo_grant?
    @user.is_a?(User) && @user.repo_member_level(@repo).positive?
  end

  def in_fetch
    @in_fetch ||= @repo.import_url.present? && @repo.in_fetch || wait_fetch
  end

  def wait_fetch
    @wait_fetch ||= !@repo.repository.has_visible_content? && @repo.in_fetch
  end

  def user_in_repo?
    @user.present? && @user.can_read_repo?(@repo)
  end

  def repo_reporter?
    @user.present? && @user.can_read_repo?(@repo)
  end

  alias :repo_viewer? :repo_reporter?

  def repo_developer?
    @user.present? && @user.can_write_repo?(@repo)
  end

  def repo_master?
    @user.present? && @user.can_admin_repo?(@repo)
  end

  def repo_admin?
    is_owner!
  end

  def repo_creator?
    @user == @repo.creator
  end

  private

  def base_setting!
    setting_page!(:setting_repo!)
  end

  def setting_page!(team_method)
    return true if @repo.visibility_public? && (repo_master? || repo_admin?)

    team_gate!(team_method) { repo_master? || repo_admin? }
  end


  def is_owner!
    @repo.owner == @user
  end

  def is_repo_member_not_admin?
    return false unless @user && @repo
    @user.id != repo.creator_id && Pundit.policy(@user, @repo).is_team_member!
  end

  # True only when @team is an actual Team namespace (not a personal Namespace).
  # Personal namespaces have type=nil; delegating to TeamPolicy on them causes
  # NamespacePolicy#method_missing to return false for every permission check.
  def team_namespace?
    @team.is_a?(Team)
  end
end
