# frozen_string_literal: true

require_relative '../../test_helper'

# Team creation and membership administration use the Web-only management
# routes. Every team is created by this class or the production fixture
# builder so defaults, member events, and danger-zone rules are exercised.
class TeamLifecycleIntegrationTest < IntegrationTests::TestCase
  setup { sign_in administrator }

  def create_team_via_web(name: "itest-team-#{SecureRandom.hex(4)}")
    post '/teams', params: { team: { name:, path: name } }
    assert_response :redirect
    Team.find_by!(path: name)
  end

  def test_create_team_invite_change_role_and_remove_member
    team = create_team_via_web

    assert_equal administrator.id, team.owner_id
    assert_equal TeamRole.system(TeamRole::MEMBER).id, team.default_role_id
    assert team.labels.exists?(name: 'bug'), 'team creation seeds the default labels'
    assert team.ticket_types.exists?(type_name: 'issue'), 'team creation seeds ticket types'
    assert team.kb_documents.exists?(title: I18n.t('knowledge_base.sample_space_name')),
           'the after-create job provisions the sample knowledge base space'

    developer = team.available_roles.find_by!(ident: TeamRole::DEVELOPER)
    post "/#{team.path}/members", params: { role_id: developer.id, user_ids: bob.id }
    assert_response :redirect
    member = team.reload.member(bob)
    assert_equal developer.id, member.role_id

    contractor = team.available_roles.find_by!(ident: TeamRole::CONTRACTOR)
    patch "/#{team.path}/members/#{member.id}/role", params: { role_id: contractor.id }
    assert_response :redirect
    assert_equal contractor.id, member.reload.role_id

    delete "/#{team.path}/members/#{member.id}"
    assert_response :redirect
    refute TeamMember.exists?(member.id)
  end

  # Creating a team repository grants no Owner record: the creator acts by
  # their team role, so a Developer pushes to it but cannot make it public,
  # delete, clear or transfer it — the team owner role holds Repo Owner
  def test_a_team_repo_creator_acts_by_their_team_role
    team = IntegrationTests::Fixtures.create_team('itest-team-creator', members: { bob => TeamRole::DEVELOPER })
    created = IntegrationTests::Fixtures.create_repo(team, path: 'itest-creator-repo', user: bob)

    assert_empty created.repo_members, 'no creator record on a team repository'
    assert_equal RepoMember::DEVELOPER, bob.repo_access_level(created)
    policy = RepoPolicy.new(bob, created)
    assert policy.push_code?
    %i[update_visibility? destroy? clear? setting?].each { |action| refute policy.public_send(action), action }
    assert RepoPolicy.new(User.find(team.owner_id), created).destroy?, 'the team owner role holds Repo Owner'

    personal = IntegrationTests::Fixtures.create_repo(bob, path: 'itest-creator-personal', user: bob)
    assert personal.repo_members.exists?(user_id: bob.id, access_level: RepoMember::OWNER),
           'a personal repository is still owned through its creator record'
  end

  # A member leaving the team keeps nothing on its repos: every grant goes,
  # Owner records included (the team owner role holds Repo Owner)
  def test_removing_a_member_revokes_their_team_repo_grants
    team = IntegrationTests::Fixtures.create_team('itest-team-revoke', members: { bob => TeamRole::DEVELOPER })
    owned = IntegrationTests::Fixtures.create_repo(team, path: 'itest-revoke-owned', user: administrator)
    owned.repo_members.create!(user: bob, access_level: :owner, invited_by: administrator)
    granted = IntegrationTests::Fixtures.create_repo(team, path: 'itest-revoke-granted', user: administrator)
    granted.repo_members.create!(user: bob, access_level: :maintainer, invited_by: administrator)

    delete "/#{team.path}/members/#{team.member(bob).id}"
    assert_response :redirect

    refute RepoMember.exists?(user_id: bob.id, repo_id: [ owned.id, granted.id ])
    refute owned.repo_members.owners.exists?, 'nothing is handed over: the team owner role is the Owner'
    stranger = User.find(bob.id)
    assert_not RepoPolicy.new(stranger, owned.reload).read?, 'a former member no longer reads a private team repo'
  end

  # A role holding Repo Viewer (member) lists every team repo, as a single
  # repo check lets it read each of them
  def test_a_reader_role_lists_every_team_repo
    team = IntegrationTests::Fixtures.create_team('itest-team-reader', members: { bob => TeamRole::MEMBER })
    hidden = IntegrationTests::Fixtures.create_repo(team, path: 'itest-reader-private', user: administrator)

    assert RepoPolicy.new(bob, hidden).read?
    assert_includes TeamPolicy::Scope.new(bob, team).resolve_repos.ids, hidden.id
  end

  # The contractor role holds no repository role (level 0): it is no repository member,
  # so the team's private repos are hidden from it like from a stranger —
  # public ones and explicit repo_members grants still show
  def test_a_contractor_is_no_repository_member
    team = IntegrationTests::Fixtures.create_team('itest-team-contractor', members: { bob => TeamRole::CONTRACTOR })
    hidden = IntegrationTests::Fixtures.create_repo(team, path: 'itest-contractor-private', user: administrator)
    granted = IntegrationTests::Fixtures.create_repo(team, path: 'itest-contractor-granted', user: administrator)
    granted.repo_members.create!(user: bob, access_level: :reader, invited_by: administrator)

    assert_not RepoPolicy.new(bob, hidden).read?
    assert RepoPolicy.new(bob, granted).read?
    ids = TeamPolicy::Scope.new(bob, team.reload).resolve_repos.ids
    assert_not_includes ids, hidden.id
    assert_includes ids, granted.id
  end

  # A role that reads tickets locally only (no global bit) and holds no
  # repository level lists the team's unbound tickets, as it may open each of
  # them; a ticket bound to a private repository follows the repository, one
  # bound to a public repository reads like anyone's
  def test_a_local_ticket_reader_lists_unbound_tickets
    team = IntegrationTests::Fixtures.create_team('itest-team-tickets')
    role = team.team_roles.create!(name: "itest ticket reader #{SecureRandom.hex(3)}", description: 'tickets, local read',
                                   permissions_1: 0b1, permissions_2: 0)
    team.team_members.create!(user_id: bob.id, role_id: role.id, active: true)
    ticket = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest unbound ticket')
    private_repo = IntegrationTests::Fixtures.create_repo(team, path: "itest-team-tickets-private-#{SecureRandom.hex(3)}",
                                                           user: administrator)
    public_repo = IntegrationTests::Fixtures.create_repo(team, path: "itest-team-tickets-public-#{SecureRandom.hex(3)}",
                                                          user: administrator, visibility: 'public')
    bound = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest bound ticket', repo_id: private_repo.id)
    public_bound = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest public bound ticket',
                                                     repo_id: public_repo.id)

    assert TicketPolicy.new(bob, ticket).read?
    assert_includes TeamPolicy::Scope.new(bob, team.reload).resolve_tickets.ids, ticket.id
    assert_not TicketPolicy.new(bob, bound).read?, 'a private repository the role does not read'
    assert TicketPolicy.new(bob, public_bound).read?, 'a public repository reads like anyone\'s'
    ids = TeamPolicy::Scope.new(bob, team.reload).resolve_tickets.ids
    assert_not_includes ids, bound.id
    assert_includes ids, public_bound.id
  end

  # A role that holds a repository level but no ticket read bit lists the
  # tickets bound to the repositories the level reads, never the unbound
  # ones (those need the bit) — the same split as a single ticket
  def test_a_member_without_the_ticket_read_bit_lists_the_bound_tickets_only
    team = IntegrationTests::Fixtures.create_team('itest-team-no-ticket-bit')
    role = team.team_roles.create!(name: "itest coder #{SecureRandom.hex(3)}", description: 'repositories only, no tickets',
                                   permissions_1: 0, permissions_2: 0, repo_access_level: RepoMember::DEVELOPER)
    team.team_members.create!(user_id: bob.id, role_id: role.id, active: true)
    unbound = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest unbound ticket')
    private_repo = IntegrationTests::Fixtures.create_repo(team, path: "itest-team-no-bit-private-#{SecureRandom.hex(3)}",
                                                           user: administrator)
    bound = IntegrationTests::Fixtures.ticket(team:, user: administrator, title: 'itest bound ticket', repo_id: private_repo.id)

    assert TicketPolicy.new(bob, bound).read?, 'read with the repository level'
    assert_not TicketPolicy.new(bob, unbound).read?, 'the team ticket read bit is missing'
    ids = TeamPolicy::Scope.new(bob, team.reload).resolve_tickets.ids
    assert_includes ids, bound.id
    assert_not_includes ids, unbound.id
  end

  def test_transfer_changes_owner_and_preserves_the_previous_owner_as_manager
    team = IntegrationTests::Fixtures.create_team(
      'itest-team-transfer', members: { bob => TeamRole::MANAGER }
    )
    post "/#{team.path}/settings/danger_zone/transfer",
         params: { owner_id: bob.id, confirm_name: team.path }

    assert_response :redirect
    assert_equal bob.id, team.reload.owner_id
    assert_equal TeamRole::OWNER, team.member(bob).team_role.ident
    assert_equal TeamRole::MANAGER, team.member(administrator).team_role.ident
  end

  def test_empty_team_can_be_deleted_from_the_danger_zone
    # The after-create job would add a sample KB document, which is a real
    # deletion blocker. Hold that job for this empty-team lifecycle case:
    # what the route hands to it is recorded instead of run.
    handed = capture_enqueues(Teams::ManageJob)
    team = create_team_via_web
    restore_singleton_method(Teams::ManageJob, :perform_later)

    assert_equal [ [ 'after_create_team', team.id ] ], handed
    assert_empty Teams::DestroyService.blockers(team)
    delete "/#{team.path}/settings/danger_zone", params: { confirm_name: team.path }

    assert_response :redirect
    assert_not Team.exists?(team.id)
    assert_not Namespace.exists?(kind: 'team', entity_id: team.id)
  ensure
    restore_singleton_method(Teams::ManageJob, :perform_later)
  end
end
