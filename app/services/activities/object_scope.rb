# frozen_string_literal: true

module Activities
  # SQL counterparts of User#repo_access_level, TicketPolicy#read!, and
  # WikiEntry#can_read?. Role predicates are evaluated per membership, not
  # per event/object; all object filtering stays in the database.
  class ObjectScope
    def initialize(user)
      @user = user
    end

    # Repositories the user may read — the SQL counterpart of
    # User#repo_access_level (Repo Viewer and above; a public repository reads
    # like anyone's): explicit repo_members grants, owned personal
    # repositories, and every team repository when the team role derives Repo
    # Viewer or more. No access opens none of the team's repositories; the
    # ones the member owns still read (the transitional owner fallback).
    def repos
      base = Repo.all
      public_repos = base.visibility_public
      return public_repos unless @user

      grants = RepoMember.where(user_id: @user.id).where('access_level >= ?', RepoMember::READER).select(:repo_id)
      owned = base.where(namespace_id: Namespace.where(owner_id: @user.id).select(:id))
        .or(base.where(namespace_id: nil, creator_id: @user.id))
      personal = owned.where(team_id: [ nil, 0 ])
      allowed = base.where(id: grants).or(personal)
      allowed = allowed.or(base.where(team_id: [ nil, 0 ])) if @user.admin?
      memberships.each do |member|
        role = member.team_role
        next unless role

        team_repos = base.where(team_id: member.team_id)
        own_team_repos = owned.where(team_id: member.team_id)
        readable = role.repo_access_level >= RepoMember::READER || @user.admin?
        # No access opens none of the team's repositories; the ones the
        # member owns still read (the transitional owner fallback)
        allowed = allowed.or(readable ? team_repos : own_team_repos)
      end
      # A repo grant may bypass a missing team role but never a team lock.
      blocked = TeamMember.where(user_id: @user.id, active: false).select(:team_id)
      visible = public_repos.or(allowed.where.not(team_id: blocked))
      @user.team_admin? ? visible.or(base.where(team_id: Team.select(:id))) : visible
    end

    # The SQL counterpart of TicketPolicy#read!: a ticket bound to a readable
    # repository — a personal repository's issues, team tickets linked to one
    # — is read with the repository; a team ticket without a repository with
    # the team role's ticket read bit
    def tickets
      base = Ticket.active
      readable = base.where(repo_id: repos.select(:id))
      teams = if @user&.team_admin?
                Team.select(:id)
              else
                memberships.select { |m| m.team_role&.read_ticket? || m.team_role&.global_read_ticket? }.map(&:team_id)
              end
      readable.or(base.where(team_id: teams, repo_id: 0))
    end

    # A pull request is read with its repository
    def pull_requests
      PullRequest.where(repo_id: repos.select(:id))
    end

    def wiki_entries
      base = WikiEntry.without_deleted.documents.where(target_id: KbDocument.select(:id))
      # KB pages/API require active team membership in addition to entry ACLs.
      return base.none unless @user
      return base.where(team_id: Team.select(:id)) if @user.team_admin?

      base = base.where(team_id: memberships.map(&:team_id))
      public_entries = base.where(public: [ WikiEntry::PUBLIC_READ, WikiEntry::PUBLIC_WRITE ])

      global_teams = memberships.select { |m| m.team_role&.global_read_wiki? }.map(&:team_id)
      direct = WikiEntryPermission.where(target_type: 'User', target_id: @user.id)
      direct_first = direct.where('wiki_entry_permissions.id = (SELECT MIN(wp.id) FROM wiki_entry_permissions wp WHERE wp.entry_id = wiki_entry_permissions.entry_id AND wp.target_type = ? AND wp.target_id = ?)', 'User', @user.id)
      owned_repos = Repo.where(creator_id: @user.id).select(:id)
      repo_permissions = WikiEntryPermission.where(target_type: 'Repo', target_id: owned_repos)
      # User-specific permissions take priority; repo permissions use the
      # first matching grant, as WikiEntry#get_permission_for does.
      repo_first = repo_permissions.where('wiki_entry_permissions.id = (SELECT MIN(wp.id) FROM wiki_entry_permissions wp WHERE wp.entry_id = wiki_entry_permissions.entry_id AND wp.target_type = ? AND wp.target_id IN (?))', 'Repo', owned_repos)
      repo_allowed = repo_first.access_read.where.not(entry_id: direct.select(:entry_id)).select(:entry_id)
      fallback = base.where(public: WikiEntry::READ_AUTHS).where.not(id: direct.select(:entry_id)).where.not(id: repo_permissions.select(:entry_id))
      public_entries.or(base.where(creator_id: @user.id)).or(base.where(team_id: global_teams))
        .or(base.where(id: direct_first.access_read.select(:entry_id))).or(base.where(id: repo_allowed)).or(fallback)
    end

    def comments
      base = Comment.all
      base.where(target_type: 'Ticket', target_id: tickets.select(:id))
        .or(base.where(target_type: 'PullRequest', target_id: pull_requests.select(:id)))
        .or(base.where(target_type: 'WikiEntry', target_id: wiki_entries.select(:id)))
        .or(base.where(target_type: 'Commit', repo_id: repos.select(:id)))
    end

    private

    def memberships
      @memberships ||= @user ? TeamMember.where(user_id: @user.id, active: true).includes(:team_role).to_a : []
    end
  end
end
