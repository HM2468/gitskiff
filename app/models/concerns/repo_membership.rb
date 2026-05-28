module RepoMembership
  extend ActiveSupport::Concern

  def team(skip_validate_overflow = false)
    @team ||= RepoTeam.new(self, skip_validate_overflow)
  end

  def all_user_ids
    user_ids = users_with_cache.map(&:id)
    return user_ids if team_id == 0
    user_ids.uniq
  end

  def all_users
    User.where(id: all_user_ids)
  end

  def users_with_cache
    UsersRepo.users_with_cache(id)
  end

  def pr_users_with_cache(assign_type)
    PullRequest.users_with_cache(id, assign_type)
  end

  def user_repo_ids_set
    @user_repo_ids_set ||= UsersRepo.user_repo_ids_set_with_cache(id)
  end

  def has_member?(user)
    member(user).present?
  end

  def member(user)
    begin
      retries ||= 0
      u_id = user.is_a?(User) ? user.id : user.to_i
      ids_set = user_repo_ids_set.find { |id_set| id_set[1] == u_id }
      return unless ids_set
      UsersRepo.find(ids_set[0])
    rescue ActiveRecord::RecordNotFound
      UsersRepo.expire_user_repo_ids_set_cache(id)
      @user_repo_ids_set = nil
      retry if (retries += 1) < 2
    end
  end

  def group_auth_by_member(user)
    nil
  end

  def team_member_by_name_or_email(name = nil, email = nil)
    user = users.where('name like ? or email like ?', name, email).first
    users_repos.where(user:) if user
  end

  def team_member_by_id(user_id)
    users_repos.find_by_user_id(user_id)
  end

  def in_team?(current_team = nil)
    if current_team
      self.team_id.to_i > 0 && current_team.is_a?(Team) && self.team_id == current_team.id
    else
      self.team_id.to_i > 0
    end
  end

  def belong_to_team?
    in_team?
  end

  def is_paid_team_repo?
    in_team?
  end

  def is_team_open_repo?(user)
    user_id = user.id
    cache_key = "repo_#{id}_user_#{user_id}"
    Rails.cache.fetch(cache_key, expires_in: 1.minutes) do
      if has_member?(user)
        return true
      elsif in_team?
        return !!namespace.member(user)
      end
      false
    end
  end

  def owner
    if namespace
      namespace_owner
    else
      creator
    end
  end

  def namespace_owner
    namespace.try(:owner)
  end

  def changed_owner(owner)
    self.update_attribute(:creator_id, owner.id)
    user_repo = self.users_repos.find_by_user_id(owner.id)
    if user_repo.present?
      user_repo.update_attribute(:repo_access, UsersRepo::MASTER)
    else
      self.team(true) << [ owner, UsersRepo::MASTER ]
    end
  end

  def member_limit_count
    1000
  end

  def left_member_count
    return @left_member_count if @left_member_count
    repo_user_ids = users_repos.pluck(:user_id).uniq
    @left_member_count = (member_limit_count - repo_user_ids.count)
  end

  def can_add_user?(user)
    return true unless !self.in_team? && self.visibility_private?
    user_id = user.is_a?(User) ? user.id : user
    namespace = self.owner.namespace
    user_ids = namespace.private_user_ids
    return false if user_ids.count >= member_limit_count && !user_ids.include?(user_id)
    true
  end

  def allow_change_private?(need_change)
    return true if users.count < 2
    return true if member_limit_count == -1 || (left_member_count >= 0 && belong_to_team?)
    if visibility_public? && [ Repo::PRIVATE.to_s, Repo::INTERNAL.to_s ].include?(need_change.to_s)
      return false if left_member_count < 0
      repo_owner = self.owner
      namespace = repo_owner.namespace
      user_ids = namespace.private_user_ids
      cur_user_ids = self.users.pluck(:id)
      return false if (cur_user_ids + user_ids).uniq.size > member_limit_count
    end
    true
  end

  def can_transfer_to?(namespace)
    true
  end

  def can_assignee_users
    @can_assignee_users ||= begin
                              can_assignee_users = []
                              can_assignee_users += users
                              if in_team?
                                can_assignee_users += namespace.users
                              end
                              can_assignee_users.uniq
                            end
  end

  def can_assignee_users_with_cache
    @can_assignee_users ||= begin
                              can_assignee_users = []
                              can_assignee_users += users_with_cache
                              if in_team?
                                can_assignee_users += namespace.users_with_cache
                              end
                              can_assignee_users.uniq
                            end
  end

  def can_assignee_user_ids
    users_proc = -> do
      repo_user_ids = self.users_repos.pluck(:user_id)
      repo_user_ids.uniq
    end

    @can_assignee_users ||= users_proc.call
  end

  def projects_with_cache
    ProjectRepoRef.projects_with_cache(id)
  end

  def projects_ids_with_cache
    ProjectRepoRef.project_ids_set_with_cache(id)
  end

  def human_brief_role(user)
    if creator_id == user.id
      'Owner'
    elsif can?(user, :is_team_member, self)
      'Member'
    else
      'Visitor'
    end
  end

  def members_info
    expose_attributes = %w[id name username email state created_at]
    users.map do |user|
      user.attributes.slice(*expose_attributes).merge('name' => user.nickname(user, team), 'avatar_url' => user.avatar_url)
    end
  end

  def members
    users_repos
  end

  def team_forbids?(action)
    return false if visibility_public?
    return false unless in_team?
    !namespace.send("#{action}_push_pull?")
  end

  def root_team?(team)
    self.namespace_id == team.id
  end

  def repo_access_human(member)
    repo_user_relation = self.users_repos.find_by_user_id(member.id)
    self.class.access_options.key(repo_user_relation.repo_access) if repo_user_relation
  end

  def can_link_tickets(current_user)
    self.in_team? && self.team.member(current_user) ? self.team.tickets.where(repo_id: [ 0, self.id ]) : self.tickets
  end

  def resource
    return [ 'Team', team_id ] if belong_to_team?

    [ 'User', creator_id ]
  end

  def ticket_close_comment(current_user)
    (self.team.blank? || !self.team.has_member?(current_user)) && !self.ticket_comment
  end

  module ClassMethods
    def access_options
      UsersRepo.access_roles
    end

    def ticket_authors_by_repos(repo_ids)
      User.joins(:tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end

    def ticket_assignees_by_repos(repo_ids)
      User.joins(:assigned_tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end
  end
end
