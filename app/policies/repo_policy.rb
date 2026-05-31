class RepoPolicy < ApplicationPolicy
  per_interrupt :is_admin!, true, except: [ :is_team_member!, :push_code!, :merge_pull_request! ]
  attr_reader :user, :repo

  include RepoConcerns::Ticket
  include RepoConcerns::PullRequest
  include RepoConcerns::Doc
  include RepoConcerns::Milestone

  def initialize(user, repo)
    super
    @user = user
    @repo = repo
    @team = repo.namespace if repo.try(:in_team?)
  end

  def quit!
    return false unless @user

    !setting! && is_repo_member_not_admin?
  end

  def apply_to_join!
    @repo.open_application? && @user.present? && !@user.already_applied?(@repo) && @user.get_access(@repo).zero?
  end

  def read!
    return true if pro_contest?
    return true if @repo.visibility_public?

    whitelist_ip!

    team_gate!(:read_repo!, @repo.visibility) { repo_reporter? || repo_admin? }
  end

  alias :read_repo! :read!
  alias :read_note! :read!

  def create_note!
    return false unless @user.kind_of?(User)
    read!
  end

  alias :write_note! :create_note!

  def destroy_note!
    destroy_access = -> { (repo_admin? || repo_master?) || (block_given? ? yield : false) }
    return true if @repo.visibility_public? && destroy_access.call

    whitelist_ip!

    team_gate!(:setting_repo!) { destroy_access.call }
  end

  alias :delete_note! :destroy_note!

  def admin!
    admin = -> { repo_admin? || repo_master? }
    return true if @repo.visibility_public? && admin.call

    whitelist_ip!

    team_gate!(:admin_repo!, @repo.visibility) { admin.call }
  end

  alias :admin_repo! :admin!

  def download_code!
    user_block?
    return true if pro_contest?
    return true if @repo.visibility_public?

    whitelist_ip!

    team_gate!(:pull_repo!, @repo.visibility) { repo_admin? || repo_viewer? }
  end

  def manage!
    whitelist_ip!

    repo_admin? || repo_master?
  end

  def manage_readonly_pull_request!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  def manage_readonly_ticket!
    @repo.present? ? RepoPolicy.new(@user, @repo).manage! : false
  end

  def fork_repo!
    user_block?
    return false unless @user.is_a?(User)
    return true if pro_contest?
    return true if @repo.visibility_public?

    whitelist_ip!

    team_gate!(:fork_repo!, @repo.visibility) { repo_admin? || repo_developer? }
  end

  def release_update!
    is_can_release = -> { repo_admin? || repo_developer? }
    return true if @repo.visibility_public? && is_can_release.call

    whitelist_ip!

    team_gate!(:setting_repo!, @repo.visibility) { is_can_release.call }
  end

  alias :write_release! :release_update!

  def destroy!
    block_without_toobig!

    whitelist_ip!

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

  alias :admin_doc!         :setting!
  alias :admin_team_member! :setting!

  def push_code!
    return true if @repo.visibility_public? && (repo_developer? || repo_admin?)

    whitelist_ip!

    team_gate!(:push_repo!, @repo.visibility) { repo_developer? || repo_admin? }
  end

  alias :scan_code! :push_code!

  def push_code_to_protected_branches!
    return true if @repo.visibility_public? && (repo_master? || repo_admin?)

    whitelist_ip!

    team_gate!(:push_repo!, @repo.visibility) { repo_master? || repo_admin? }
  end

  def open_source!
    if @repo.visibility_public? && !@repo.allow_change_private?('private')
      raise Pundit::RepoMembersOverFlow.new(('The current repository members have exceeded the limit. The maximum number of collaborators for this repository is %{limit_count}.' % { limit_count: @repo.member_limit_count }))
    end

    if @repo.visibility_private? && @repo.root && !repo.root.visibility_public?
      raise Pundit::ModifyPrivateForkPublicProperty.new('The source repository is private, the forked repository cannot be set as public!')
    end

    whitelist_ip!

    team_gate!(:open_source_repo!, nil) { repo_admin? }
  end

  def read_team_member!
    return true if @repo.visibility_public?
    return true if pro_contest?

    whitelist_ip!

    team_gate!(:read_repo!, @repo.visibility) { repo_reporter? || repo_admin? }
  end

  def is_team_member!
    return true if @repo.visibility_public? && repo_reporter?
    return false if @user.present? && @user.super_admin? && @user.get_access(@repo) == 0

    whitelist_ip!

    team_gate!(:global_setting_repo!, nil) { repo_reporter? || repo_admin? }
  end

  def create_branch!
    push_code! && !in_fetch
  end

  protected

  # Delegates permission to TeamPolicy when the repo lives in a team namespace;
  # otherwise evaluates the block directly. This removes the repeated
  # `if team_namespace? … else … end` pattern from every permission method.
  #
  # Pass visibility explicitly when the team method accepts it; omit or pass
  # nil to call the team method with no positional argument (e.g. open_source_repo!).
  #
  # Usage:
  #   team_gate!(:read_repo!, @repo.visibility) { repo_reporter? }
  #   team_gate!(:push_repo!, @repo.visibility) { repo_developer? }
  #   team_gate!(:open_source_repo!)            { repo_admin? }
  def team_gate!(team_method, visibility = :_default, &local_check)
    if team_namespace?
      policy = Pundit.policy(@user, @team)
      if visibility == :_default
        policy.public_send(team_method, @repo.visibility, &local_check)
      elsif visibility.nil?
        policy.public_send(team_method, &local_check)
      else
        policy.public_send(team_method, visibility, &local_check)
      end
    else
      local_check.call
    end
  end

  def in_fetch
    @in_fetch ||= (!@repo.import_url.blank? || @repo.fork?) && @repo.in_fetch || wait_fork
  end

  def wait_fork
    @wait_fork ||= !@repo.repository.has_visible_content? && @repo.in_fetch
  end

  def user_in_repo?
    @user.present? && @user.get_access(@repo) > 0
  end

  def repo_reporter?
    @user.present? && @user.get_access(@repo) >= UsersRepo::REPORTER
  end

  def repo_viewer?
    @user.present? && @user.get_access(@repo) >= UsersRepo::VIEWER
  end

  def repo_developer?
    @user.present? && @user.get_access(@repo) >= UsersRepo::DEVELOPER
  end

  def repo_master?
    @user.present? && @user.get_access(@repo) >= UsersRepo::MASTER
  end

  def repo_admin?
    is_owner!
  end

  def repo_creator?
    @user == @repo.creator
  end

  private

  def base_setting!
    return true if @repo.visibility_public? && (repo_master? || repo_admin?)

    team_gate!(:setting_repo!) { repo_master? || repo_admin? }
  end

  def pro_contest?
    if @repo.pro_contest? && !@repo.visibility_public?
      contest = Contest.find_by_identity(@repo.come_from) if @repo.come_from.present?
      return true if contest && contest.judges.include?("#{@user.id}")
    end
    false
  end

  def is_owner!
    @repo.owner == @user
  end

  def is_repo_member_not_admin?
    return false unless @user && @repo

    @user.id != repo.creator_id &&
      Pundit.policy(@user, @repo).is_team_member! &&
      @user.get_access(@repo) < UsersRepo::MASTER
  end

  def whitelist_ip!; end

  # True only when @team is an actual Team namespace (not a personal Namespace).
  # Personal namespaces have type=nil; delegating to TeamPolicy on them causes
  # NamespacePolicy#method_missing to return false for every permission check.
  def team_namespace?
    @team.present? && @team.try(:type) == 'Team'
  end
end
