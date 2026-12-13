module RepoMembership
  extend ActiveSupport::Concern

  def owner
    namespace ? namespace_owner : creator
  end

  def namespace_owner
    namespace.try(:owner)
  end

  def changed_owner(new_owner)
    update_attribute(:creator_id, new_owner.id)
  end

  def member?(user)
    return false unless user.is_a?(User)
    return true if repo_members.exists?(user_id: user.id)
    return user == owner unless team_scoped?
    team&.has_member?(user)
  end

  # Users assignable/selectable on this repo: team members plus direct repo
  # members (external collaborators), deduplicated.
  def can_assignee_users
    @can_assignee_users ||= begin
      users = team_scoped? ? team&.users.to_a : [ owner ]
      users += User.joins(:repo_members).where(repo_members: { repo_id: id }).to_a
      users.compact.uniq
    end
  end

  # Direct grants, the owner and users whose active team role grants repo access.
  def member_users
    direct = User.where(id: repo_members.select(:user_id)).or(User.where(id: owner&.id))
    return direct unless team_scoped?

    memberships = team.team_members
    inherited = memberships.where(active: true).joins(:team_role)
                           .where(team_roles: { repo_access_level: RepoMember::READER.. })
    direct.or(User.where(id: inherited.select(:user_id)))
          .where.not(id: memberships.where(active: false).where.not(user_id: nil).select(:user_id))
  end

  def can_assignee_user_ids
    @can_assignee_user_ids ||= can_assignee_users.map(&:id)
  end

  def human_brief_role(user)
    if creator_id == user.id
      'Owner'
    elsif team_scoped? && team&.has_member?(user)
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

  def team_forbids?(action)
    return false if visibility_public?
    return false unless team_scoped?
    !team&.public_send("#{action}_push_pull?")
  end

  def root_team?(team)
    namespace&.entity_id == team.id
  end

  def can_link_issues(current_user)
    return issues unless team_scoped? && (current_user&.team_admin? || team&.has_member?(current_user))

    team.tickets.where(repo_id: [ 0, id ])
  end

  def resource
    return [ 'Team', team_id ] if team_scoped?
    [ 'User', creator_id ]
  end


  def is_team_open_repo?(user)
    return true if team_scoped? && team&.has_member?(user)
    visibility_public?
  end

  module ClassMethods
    def issue_authors_by_repos(repo_ids)
      User.joins(:tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end

    def issue_assignees_by_repos(repo_ids)
      User.joins(:assigned_tickets)
          .where(tickets: { repo_id: repo_ids })
          .group('users.id')
    end
  end
end
