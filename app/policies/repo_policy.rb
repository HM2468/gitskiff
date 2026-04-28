class RepoPolicy < ApplicationPolicy
  per_interrupt :creator_block!, false
  per_interrupt :is_admin!, true, except: [ :is_team_member!, :push_code!, :merge_pull_request! ]
  per_interrupt :repo_block!, false, except: [ :read!, :destroy!, :unblock!, :is_team_member! ]
  attr_reader :user, :repo

  include RepoConcerns::Ticket
  include RepoConcerns::PullRequest
  include RepoConcerns::Doc
  include RepoConcerns::Milestone

  def initialize(user, repo)
    super
    @user       = user
    @repo    = repo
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

    read = -> { repo_reporter? || repo_admin? }
    if group.present?
      Pundit.policy(@user, group).read_repo!(@repo.visibility) { read.call }
    elsif @team.present?
      Pundit.policy(@user, @team).read_repo!(@repo.visibility) { read.call }
    else
      read.call
    end
  end

  alias :read_repo! :read!

  alias :read_note! :read!
  # alias :write_note! :read!
  # alias :create_note! :read!

  def create_note!
    return false unless @user.kind_of?(User)
    read!
  end

  alias :write_note! :create_note!

  def destroy_note!
    destroy_access = -> {
      return true if repo_admin? || repo_master?

      block_given? ? yield : false
    }
    return true if @repo.visibility_public? && destroy_access.call

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).setting_repo!(@repo.visibility) { destroy_access.call }
    elsif @team.present?
      Pundit.policy(@user, @team).setting_repo! { destroy_access.call }
    else
      destroy_access.call
    end
  end

  alias :delete_note! :destroy_note!

  def admin!
    admin = -> { repo_admin? || repo_master? }
    return true if @repo.visibility_public? && admin.call

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).admin_repo!(@repo.visibility) { admin.call }
    elsif @team.present?
      Pundit.policy(@user, @team).admin_repo!(@repo.visibility) { admin.call }
    else
      admin.call
    end
  end

  alias :admin_repo! :admin!

  def download_code!
    user_block?
    return true if pro_contest?
    return true if @repo.visibility_public?

    whitelist_ip!

    download = -> { repo_admin? || repo_viewer? }
    if group.present?
      Pundit.policy(@user, group).pull_repo!(@repo.visibility) { download.call }
    elsif @team.present?
      Pundit.policy(@user, @team).pull_repo!(@repo.visibility) { download.call }
    else
      download.call
    end
  end

  def manage!
    whitelist_ip!

    return true if repo_admin? || repo_master?
    false
  end

  def manage_readonly_pull_request!
    if @repo.present?
      return true unless @repo.readonly_pull_request?
      RepoPolicy.new(@user, @repo).manage!
    else
      false
    end
  end

  def manage_readonly_ticket!
    if @repo.present?
      return true unless @repo.readonly_ticket?

      RepoPolicy.new(@user, @repo).manage!
    else
      false
    end
  end

  def fork_repo!
    user_block?
    return false unless @user.is_a?(User)
    return true if pro_contest?
    return true if @repo.visibility_public?

    whitelist_ip!

    is_can_fork = -> { repo_admin? || repo_developer? }
    if group.present?
      Pundit.policy(@user, group).fork_repo!(@repo.visibility) { is_can_fork.call }
    elsif @team.present?
      Pundit.policy(@user, @team).fork_repo!(@repo.visibility) { is_can_fork.call }
    else
      is_can_fork.call
    end
  end

  def release_update!
    is_can_release = -> { repo_admin? || repo_developer? }
    return true if @repo.visibility_public? && is_can_release.call

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).setting_repo!(@repo.visibility) { is_can_release.call }
    elsif @team.present?
      Pundit.policy(@user, @team).setting_repo!(@repo.visibility) { is_can_release.call }
    else
      is_can_release.call
    end
  end

  alias :write_release! :release_update!

  def destroy!
    block_without_toobig!

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).destroy_repo!(@repo.visibility) do
        return true if repo_admin?
        block_given? ? yield : false
      end
    elsif @team.present?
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
  # alias :change_namespace! :destroy!
  # alias :rename_repo! :destroy!
  def rename_repo!
    repo_block!
    destroy!
  end

  def change_namespace!
    repo_block!
    destroy!
  end

  def unblock!
    block_without_toobig!
    base_setting!
  end

  def setting!
    base_setting!
  end

  alias :admin_doc! :setting!
  alias :admin_team_member! :setting!

  def push_code!
    return true if @repo.visibility_public? && (repo_developer? || repo_admin?)

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).push_repo!(@repo.visibility) { repo_developer? || repo_admin? }
    elsif @team.present?
      Pundit.policy(@user, @team).push_repo!(@repo.visibility) { repo_developer? || repo_admin? }
    else
      repo_developer? || repo_admin?
    end
  end

  alias :scan_code! :push_code!

  def push_code_to_protected_branches!
    return true if @repo.visibility_public? && (repo_master? || repo_admin?)

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).push_repo!(@repo.visibility) { repo_master? || repo_admin? }
    elsif @team.present?
      Pundit.policy(@user, @team).push_repo!(@repo.visibility) { repo_master? || repo_admin? }
    else
      repo_master? || repo_admin?
    end
  end

  def open_source!
    # if @repo.visibility_public? && @repo.fork? && @repo.root && @repo.root.in_team?
    #   raise Pundit::ModifyEntForkRepoPublicProperty.new('Changing the open source attribute of the Fork repository of the team repository is prohibited.')
    # end

    if @repo.visibility_public? && !@repo.allow_change_private?('private')
      raise Pundit::RepoMembersOverFlow.new(('The current repository members have exceeded the limit. The maximum number of collaborators for this repository is %{limit_count}.' % { limit_count: @repo.member_limit_count }))
    end

    if @repo.visibility_private? && @repo.root && !repo.root.visibility_public?
      raise Pundit::ModifyPrivateForkPublicProperty.new('The source repository is private, the forked repository cannot be set as public!')
    end

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).open_source_repo!(@repo.visibility) { repo_admin? }
    elsif @team.present?
      Pundit.policy(@user, @team).open_source_repo! { repo_admin? }
    else
      repo_admin?
    end
  end

  def read_team_member!
    return true if @repo.visibility_public?
    return true if pro_contest?

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).read_repo!(@repo.visibility) { repo_reporter? || repo_admin? }
    elsif @team.present?
      Pundit.policy(@user, @team).read_repo!(@repo.visibility) { repo_reporter? || repo_admin? }
    else
      repo_reporter? || repo_admin?
    end
  end

  def is_team_member!
    return true if @repo.visibility_public? && repo_reporter?
    return false if @user.present? && @user.is_admin? && @user.get_access(@repo) == 0

    whitelist_ip!

    if group.present?
      Pundit.policy(@user, group).is_team_member!(@repo.visibility) { repo_reporter? || repo_admin? }
    elsif @team.present?
      Pundit.policy(@user, @team).global_setting_repo! { repo_reporter? || repo_admin? }
    else
      repo_reporter? || repo_admin?
    end
  end

  def create_branch!
    push_code! && !in_fetch
  end

  protected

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

    if group.present?
      GroupPolicy.new(@user, group).setting_repo!(@repo.visibility) { repo_master? || repo_admin? }
    elsif @team.present?
      TeamPolicy.new(@user, @team).setting_repo! { repo_master? || repo_admin? }
    else
      repo_master? || repo_admin?
    end
  end

  def pro_contest?
    if @repo.pro_contest? && !@repo.visibility_public?
      contest = Contest.find_by_identity(@repo.come_from) if @repo.come_from.present?
      return true if contest && contest.judges.include?("#{@user.id}")
    end
    false
  end

  def repo_block!
    if @repo.block?
      raise Pundit::NotAuthorizedError, 'The repository has been blocked and you cannot access it'
    else
      true
    end
  end

  def block_without_toobig!
    if @repo.block? && !@repo.too_big?
      raise Pundit::NotAuthorizedError.new(@repo.block_desc)
    else
      true
    end
  end

  def is_owner!
    @repo.owner == @user
  end

  def creator_block!
    if @repo.creator.block?
      raise Pundit::NotAuthorizedError.new('The repository creator has been blocked and you cannot access this repository')
    else
      true
    end
  end

  def group
    return nil unless @repo.present?

    @group ||= nil
  end

  def is_repo_member_not_admin?
    return false unless @user && @repo

    @user.id != repo.creator_id &&
      Pundit.policy(@user, @repo).is_team_member! &&
      @user.get_access(@repo) < UsersRepo::MASTER
  end

  def whitelist_ip!;end
end
