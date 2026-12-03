# frozen_string_literal: true

# Builds the inputs of a policy check in memory: users, teams with their
# members' roles, repos and explicit repo grants. Nothing is saved. The two
# lookups that would read membership rows answer from what the test declared:
#
#   User#team_member(team)        -> the TeamMember added with #join
#   User#repo_member_level(repo)  -> the repo_members level given with #grant
#
# Everything above them is production code: User#repo_access_level, the
# TeamRole bitmasks (built from TeamRole.builtin_roles, not the seeded rows),
# and the delegation between the policies.
module PolicyTestHelper
  # The Pundit::* denial errors are defined in ApplicationPolicy's body, so
  # they exist only once it is loaded
  ApplicationPolicy

  BUILTIN_IDENTS = [ TeamRole::OWNER, TeamRole::MANAGER, TeamRole::MAINTAINER, TeamRole::DEVELOPER,
                     TeamRole::MEMBER, TeamRole::CONTRACTOR ].freeze

  def next_policy_id
    @next_policy_id = (@next_policy_id || 1000) + 1
  end

  def builtin_role(ident)
    attrs = TeamRole.builtin_roles.find { |role| role[:ident] == ident }
    raise ArgumentError, "unknown builtin role #{ident}" unless attrs

    TeamRole.new(attrs.merge(id: next_policy_id))
  end

  # checked: { 'general' => { 'ticket' => %w[read create] }, 'global' => {...},
  # 'resident' => {...}, 'admin' => {...} } — TeamRole.permissions_from_actions.
  # repo_access_level: the role's repository role (0 … 50)
  def custom_role(checked, repo_access_level: 0)
    p1, p2 = TeamRole.permissions_from_actions(checked)
    TeamRole.new(id: next_policy_id, name: 'itest custom', permissions_1: p1, permissions_2: p2,
                 repo_access_level:)
  end

  def build_user(super_admin: false, blocked: false, platform_admin: false)
    id = next_policy_id
    user = User.new(id:, username: "policy-user-#{id}", name: "policy user #{id}",
                    role: super_admin ? User::ADMINS[:SUPER_ADMIN] : 0, admin: platform_admin,
                    state: blocked ? 'blocked' : 'active')
    memberships = {}
    repo_levels = {}
    user.define_singleton_method(:team_member) { |team| memberships[team.id] }
    user.define_singleton_method(:repo_member_level) { |repo| repo_levels.fetch(repo.id, 0) }
    user.instance_variable_set(:@policy_memberships, memberships)
    user.instance_variable_set(:@policy_repo_levels, repo_levels)
    user
  end

  def build_team(owner: build_user)
    Team.new(id: next_policy_id, name: "policy team #{owner.id}", path: "policy-team-#{owner.id}", owner:)
  end

  # Adds user to team with role (a TeamRole or a builtin ident)
  def join(user, team, role, active: true)
    role = builtin_role(role) if role.is_a?(String)
    member = TeamMember.new(id: next_policy_id, user:, team:, team_role: role, active:)
    user.instance_variable_get(:@policy_memberships)[team.id] = member
    member
  end

  # An explicit repo_members row: :reader / :developer / :maintainer / :admin / :owner
  def grant(user, repo, level)
    user.instance_variable_get(:@policy_repo_levels)[repo.id] = RepoMember.access_levels.fetch(level.to_s)
  end

  # team: a team repo (owned by the team's owner); otherwise a personal repo of owner
  def build_repo(team: nil, owner: nil, creator: nil, visibility: 'private', archived: false)
    owner ||= team ? team.owner : build_user
    namespace = if team
                  Namespace.new(id: next_policy_id, kind: 'team', entity_id: team.id, team:, owner: team.owner)
                else
                  Namespace.new(id: next_policy_id, kind: 'user', entity_id: owner.id, owner:)
                end
    Repo.new(id: next_policy_id, name: "policy-repo-#{owner.id}", path: "policy-repo-#{owner.id}",
             namespace:, team:, creator: creator || owner, visibility:, archived:)
  end

  # A repo ticket when repo is given, a team ticket otherwise. participants:
  # the users of Ticket#participant_ids besides the author (collaborators,
  # assignee).
  def build_ticket(author:, team: nil, repo: nil, participants: [])
    ticket = Ticket.new(id: next_policy_id, team:, team_id: team&.id.to_i, repo:, repo_id: repo&.id.to_i,
                        author_id: author.id)
    ids = [ author.id, *participants.map(&:id) ]
    ticket.define_singleton_method(:participant_ids) { ids }
    ticket
  end

  # protection: the target branch's state ('none' / 'protected' / 'readonly');
  # can_merge: what its protection policy answers for user_can_merge?
  def build_pull_request(repo:, author:, protection: 'none', can_merge: false)
    pull = PullRequest.new(id: next_policy_id, repo:, author_id: author.id)
    protection_policy = Struct.new(:can_merge) { def user_can_merge?(_user) = can_merge }.new(can_merge)
    pull.define_singleton_method(:target_branch_protection_state) { protection }
    pull.define_singleton_method(:current_protection_policy) { protection == 'protected' ? protection_policy : nil }
    pull
  end

  def allowed?(user, record, action)
    Pundit.policy(user, record).public_send(:"#{action}?")
  end

  # Actions whose answer is true, out of actions
  def allowed_actions(user, record, actions)
    actions.select { |action| allowed?(user, record, action) }
  end
end
