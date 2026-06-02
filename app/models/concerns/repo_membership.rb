module RepoMembership
  extend ActiveSupport::Concern

  def in_team?(current_team = nil)
    if current_team
      self.team_id.to_i > 0 && current_team.is_a?(Team) && self.team_id == current_team.id
    else
      self.team_id.to_i > 0
    end
  end

  alias :belong_to_team? :in_team?
  alias :is_paid_team_repo? :in_team?

  def owner
    namespace ? namespace_owner : creator
  end

  def namespace_owner
    namespace.try(:owner)
  end

  def changed_owner(new_owner)
    update_attribute(:creator_id, new_owner.id)
  end

  def has_member?(user)
    return user == owner unless in_team?
    namespace.try(:has_member?, user)
  end

  def can_assignee_users
    @can_assignee_users ||= begin
      users = in_team? ? namespace.users : [ owner ]
      users.uniq
    end
  end

  alias :can_assignee_users_with_cache :can_assignee_users

  def can_assignee_user_ids
    @can_assignee_user_ids ||= can_assignee_users.map(&:id)
  end

  def human_brief_role(user)
    if creator_id == user.id
      'Owner'
    elsif in_team? && namespace.has_member?(user)
      'Member'
    else
      'Visitor'
    end
  end

  def members_info
    expose_attributes = %w[id name username email state created_at]
    can_assignee_users.map do |user|
      user.attributes.slice(*expose_attributes).merge('name' => user.display_name, 'avatar_url' => user.avatar_url)
    end
  end

  def members
    []
  end

  def team_forbids?(action)
    return false if visibility_public?
    return false unless in_team?
    !namespace.send("#{action}_push_pull?")
  end

  def root_team?(team)
    self.namespace_id == team.id
  end

  def can_link_tickets(current_user)
    self.in_team? && namespace.has_member?(current_user) ? namespace.tickets.where(repo_id: [ 0, self.id ]) : self.tickets
  end

  def resource
    return [ 'Team', team_id ] if belong_to_team?
    [ 'User', creator_id ]
  end

  def ticket_close_comment(current_user)
    (!in_team? || !namespace.has_member?(current_user)) && !self.ticket_comment
  end

  def member_limit_count
    1000
  end

  def can_add_user?(_user)
    true
  end

  def allow_change_private?(_need_change)
    true
  end

  def can_transfer_to?(_namespace)
    true
  end

  def is_team_open_repo?(user)
    return true if in_team? && namespace.has_member?(user)
    visibility_public?
  end

  # group_auth_by_member kept for interface compatibility
  def group_auth_by_member(_user)
    nil
  end

  # team_member_by_id kept for git-layer hooks that look up a user by id
  def team_member_by_id(_user_id)
    nil
  end

  module ClassMethods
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
