# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# RepoPolicy (with its ticket / pull request / wiki concerns) on the repository
# role ladder (docs/repo_permissions.md): team repos per builtin role and
# visibility, personal repos, explicit repo_members grants. Every gate reads
# User#repo_access_level — the team role's repository role, a grant, the
# public floor — the tickets of a team repo included.
class RepoPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  ACTIONS = %i[
    read download_code push_code setting webhook deploy_key lfs admin_wiki manage
    open_source archive update_visibility destroy clear release_update
    read_pull_request create_pull_request update_pull_request merge_pull_request close_pull_request review
    read_ticket create_ticket update_ticket update_ticket_main destroy_ticket bind_ticket
    read_wiki write_wiki update_wiki destroy_wiki create_comment destroy_comment
  ].freeze

  # Repo Viewer: reading everything, commenting
  VIEWER = %i[read download_code read_pull_request read_ticket read_wiki create_comment].freeze
  # Repo Developer: pushing, pull requests and reviews, tickets, creating wiki
  # pages (editing / deleting their own pages answers through the block below)
  DEVELOPER = VIEWER + %i[push_code create_pull_request merge_pull_request review
                          create_ticket update_ticket update_ticket_main write_wiki].freeze
  # Repo Maintainer: other people's pull requests, comments, wiki pages,
  # tickets (linking / unlinking included) and releases
  MAINTAINER = DEVELOPER + %i[destroy_comment update_pull_request close_pull_request
                              update_wiki destroy_wiki release_update destroy_ticket bind_ticket].freeze
  # Repo Admin: every settings page, visibility, archive
  ADMIN = MAINTAINER + %i[setting webhook deploy_key lfs admin_wiki manage
                          open_source archive update_visibility].freeze
  # Repo Owner: Admin plus deleting, transferring and clearing
  OWNER = ACTIONS
  MANAGER = ADMIN

  # The matrices above take no block, so the author rules (own wiki page, own
  # comment, own release) answer false there; they are tested with their
  # blocks below.

  # The contractor holds no repository role: on a private team repo it is no
  # repository member, the tickets bound to it included
  CONTRACTOR = [].freeze

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @users = { TeamRole::OWNER => @owner }
    [ TeamRole::MANAGER, TeamRole::MAINTAINER, TeamRole::DEVELOPER, TeamRole::MEMBER, TeamRole::CONTRACTOR ].each do |ident|
      @users[ident] = build_user.tap { |user| join(user, @team, ident) }
    end
  end

  test 'private team repo matrix' do
    repo = build_repo(team: @team)
    assert_equal ACTIONS.sort, (ADMIN + %i[destroy clear]).sort, 'the ladder constants cover every action'

    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::MAINTAINER => MAINTAINER,
      TeamRole::DEVELOPER => DEVELOPER, TeamRole::MEMBER => VIEWER, TeamRole::CONTRACTOR => CONTRACTOR
    }

    expected.each do |ident, actions|
      assert_equal actions.sort, allowed_actions(@users.fetch(ident), repo, ACTIONS).sort, "#{ident} on a private team repo"
    end
    assert_empty allowed_actions(build_user, repo, ACTIONS), 'non-member on a private team repo'
  end

  # A custom role has no repository bits: it acts by its repository role
  # alone, the tickets of the repository included — a ticket read bit adds
  # nothing to them (TicketPolicy: only an unbound team ticket asks the bits)
  test 'a custom role acts by its repository role alone' do
    repo = build_repo(team: @team)

    { 0 => [], RepoMember::READER => VIEWER, RepoMember::DEVELOPER => DEVELOPER,
      RepoMember::MAINTAINER => MAINTAINER, RepoMember::ADMIN => ADMIN, RepoMember::OWNER => OWNER }.each do |level, expected|
      user = build_user
      join(user, @team, custom_role({}, repo_access_level: level))

      assert_equal expected.sort, allowed_actions(user, repo, ACTIONS).sort, "repository role #{level}"
    end

    ticket_reader = build_user
    join(ticket_reader, @team, custom_role({ 'general' => { 'ticket' => %w[read] }, 'global' => { 'ticket' => %w[read] } }))
    assert_not allowed?(ticket_reader, repo, :read_ticket), 'the team ticket read bit alone opens no private repository'
  end

  # A knowledge base read bit without a repository role opens no wiki of a
  # private team repo — the contractor, or a custom role of that shape; public
  # repos are readable by everyone anyway
  test 'reading a private wiki needs the repository role, not just the team bit' do
    wiki_reader = build_user.tap do |user|
      join(user, @team, custom_role({ 'general' => { 'wiki' => %w[read] }, 'global' => { 'wiki' => %w[read] } }))
    end

    assert_not allowed?(wiki_reader, build_repo(team: @team), :read_wiki)
    assert allowed?(wiki_reader, build_repo(team: @team, visibility: 'public'), :read_wiki)
    assert_not allowed?(@users.fetch(TeamRole::CONTRACTOR), build_repo(team: @team), :read_wiki)
  end

  # Anyone signed in may read, comment and open pull requests; everything else
  # still follows the role (the public floor is Repo Viewer)
  test 'public team repo matrix' do
    repo = build_repo(team: @team, visibility: 'public')
    public_contribution = VIEWER + %i[create_pull_request]
    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::MAINTAINER => MAINTAINER,
      TeamRole::DEVELOPER => DEVELOPER, TeamRole::MEMBER => public_contribution,
      TeamRole::CONTRACTOR => public_contribution
    }

    expected.each do |ident, actions|
      assert_equal actions.sort, allowed_actions(@users.fetch(ident), repo, ACTIONS).sort, "#{ident} on a public team repo"
    end
    assert_equal public_contribution.sort, allowed_actions(build_user, repo, ACTIONS).sort, 'non-member on a public team repo'
  end

  test 'the access level follows the repository role of the team role' do
    repo = build_repo(team: @team)
    expected = {
      TeamRole::OWNER => RepoMember::OWNER, # the team owner holds Repo Owner
      TeamRole::MANAGER => RepoMember::ADMIN,
      TeamRole::MAINTAINER => RepoMember::MAINTAINER,
      TeamRole::DEVELOPER => RepoMember::DEVELOPER,
      TeamRole::MEMBER => RepoMember::READER,
      TeamRole::CONTRACTOR => 0 # no repository role: not a repository member
    }

    expected.each do |ident, level|
      assert_equal level, @users.fetch(ident).repo_access_level(repo), ident
    end
    assert_equal 0, build_user.repo_access_level(repo), 'non-member of a private team repo'
    assert_equal RepoMember::READER, build_user.repo_access_level(build_repo(team: @team, visibility: 'public')), 'public floor'
  end

  # The grant raises the level: Admin opens the settings, visibility and
  # archive; deleting and clearing stay with Repo Owner
  test 'a repo_members admin grant opens the settings to a team developer' do
    repo = build_repo(team: @team)
    developer = @users.fetch(TeamRole::DEVELOPER)
    promoted = build_user
    join(promoted, @team, TeamRole::DEVELOPER)
    grant(promoted, repo, :admin)

    assert_not allowed?(developer, repo, :setting)
    assert allowed?(promoted, repo, :setting)
    assert allowed?(promoted, repo, :destroy_comment)
    assert allowed?(promoted, repo, :update_visibility)
    assert allowed?(promoted, repo, :archive)
    assert_not allowed?(promoted, repo, :destroy), 'deleting needs Repo Owner'
    assert_not allowed?(promoted, repo, :clear), 'clearing needs Repo Owner'
  end

  test 'a personal repo belongs to its owner' do
    owner = build_user
    repo = build_repo(owner:)

    assert_equal ACTIONS.sort, allowed_actions(owner, repo, ACTIONS).sort
    assert_empty allowed_actions(build_user, repo, ACTIONS), 'other users on a private personal repo'
  end

  test 'repo_members grants on a personal repo' do
    repo = build_repo(owner: build_user)
    viewer = build_user
    grant(viewer, repo, :reader)
    developer = build_user
    grant(developer, repo, :developer)
    admin = build_user
    grant(admin, repo, :admin)
    co_owner = build_user
    grant(co_owner, repo, :owner)

    assert_equal VIEWER.sort, allowed_actions(viewer, repo, ACTIONS).sort
    assert_equal DEVELOPER.sort, allowed_actions(developer, repo, ACTIONS).sort
    assert_equal ADMIN.sort, allowed_actions(admin, repo, ACTIONS).sort, 'visibility is a Repo Admin task'
    assert_equal OWNER.sort, allowed_actions(co_owner, repo, ACTIONS).sort
  end

  test 'a public personal repo is readable by everyone and writable by nobody else' do
    repo = build_repo(owner: build_user, visibility: 'public')
    visitor = build_user

    assert allowed?(visitor, repo, :read)
    assert allowed?(visitor, repo, :create_comment)
    assert allowed?(visitor, repo, :create_pull_request)
    assert_not allowed?(visitor, repo, :push_code)
    assert_not allowed?(visitor, repo, :setting)
    assert_not allowed?(visitor, repo, :merge_pull_request)
  end

  test 'anonymous visitors may only read public repos' do
    public_repo = build_repo(team: @team, visibility: 'public')
    private_repo = build_repo(team: @team)

    assert allowed?(nil, public_repo, :read)
    assert_not allowed?(nil, public_repo, :create_comment)
    assert_not allowed?(nil, public_repo, :create_pull_request)
    assert_not allowed?(nil, public_repo, :push_code)
    assert_not allowed?(nil, private_repo, :read)
  end

  test 'merging into an unprotected branch needs Repo Developer' do
    repo = build_repo(team: @team)
    member_with_grant = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    grant(member_with_grant, repo, :developer)

    assert allowed?(@users.fetch(TeamRole::DEVELOPER), repo, :merge_pull_request)
    assert allowed?(member_with_grant, repo, :merge_pull_request), 'a member granted Repo Developer on the repo'
    assert_not allowed?(@users.fetch(TeamRole::MEMBER), repo, :merge_pull_request), 'Repo Viewer'
  end

  test 'maintainers edit and close pull requests, developers review' do
    personal = build_repo(owner: build_user)
    maintainer = build_user.tap { |user| grant(user, personal, :maintainer) }
    developer = build_user.tap { |user| grant(user, personal, :developer) }
    viewer = build_user.tap { |user| grant(user, personal, :reader) }
    team_repo = build_repo(team: @team)
    team_maintainer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    grant(team_maintainer, team_repo, :maintainer)

    %i[update_pull_request close_pull_request merge_pull_request review].each do |action|
      assert allowed?(maintainer, personal, action), "maintainer #{action}"
      assert allowed?(team_maintainer, team_repo, action), "team developer granted maintainer #{action}"
    end
    assert_not allowed?(developer, personal, :update_pull_request)
    assert_not allowed?(developer, personal, :close_pull_request)
    assert allowed?(developer, personal, :review), 'reviewing is Repo Developer'
    assert_not allowed?(viewer, personal, :review)
    assert_not allowed?(maintainer, personal, :setting), 'settings stay with admin'
  end

  # An outside collaborator of a private team repo acts by the granted repo
  # role; team tickets are read with Repo Viewer, the owner level deletes and
  # clears too
  test 'an outside collaborator acts by their repo grant' do
    repo = build_repo(team: @team)
    viewer = build_user.tap { |user| grant(user, repo, :reader) }
    developer = build_user.tap { |user| grant(user, repo, :developer) }
    admin = build_user.tap { |user| grant(user, repo, :admin) }
    owner = build_user.tap { |user| grant(user, repo, :owner) }

    assert_equal VIEWER.sort, allowed_actions(viewer, repo, ACTIONS).sort
    assert_equal DEVELOPER.sort, allowed_actions(developer, repo, ACTIONS).sort
    assert_equal ADMIN.sort, allowed_actions(admin, repo, ACTIONS).sort
    assert_equal OWNER.sort, allowed_actions(owner, repo, ACTIONS).sort
  end

  test 'a member granted more than their role acts by the grant' do
    repo = build_repo(team: @team)
    contractor = build_user.tap { |user| join(user, @team, TeamRole::CONTRACTOR) }
    grant(contractor, repo, :developer)

    assert allowed?(contractor, repo, :push_code)
    assert allowed?(contractor, repo, :create_ticket)
    assert allowed?(contractor, repo, :create_pull_request)
    assert allowed?(contractor, repo, :write_wiki)
  end

  # A locked member is a stranger: nothing on a private repository, and on a
  # public one exactly what any signed-in outsider gets
  test 'a member locked by the team is a stranger, grant or not' do
    repo = build_repo(team: @team)
    locked = build_user
    join(locked, @team, TeamRole::MANAGER, active: false)
    grant(locked, repo, :admin)

    assert_empty allowed_actions(locked, repo, ACTIONS)
    assert_equal RepoMember::NO_ACCESS, locked.repo_access_level(repo)

    public_repo = build_repo(team: @team, visibility: 'public')
    grant(locked, public_repo, :admin)
    assert_equal RepoMember::READER, locked.repo_access_level(public_repo)
    assert_equal allowed_actions(build_user, public_repo, ACTIONS), allowed_actions(locked, public_repo, ACTIONS)
  end

  # Releases: Repo Maintainer edits and deletes every release, a Repo Developer
  # only their own; without a release the gate answers for "any release"
  test 'editing a release is for maintainers, or the author among developers' do
    repo = build_repo(team: @team)
    developer = @users.fetch(TeamRole::DEVELOPER)
    release = Struct.new(:author_id)

    assert RepoPolicy.new(developer, repo).release_update!(release.new(developer.id)), 'developer, own release'
    assert_not RepoPolicy.new(developer, repo).release_update!(release.new(@owner.id)), "developer, somebody else's release"
    assert RepoPolicy.new(@users.fetch(TeamRole::MAINTAINER), repo).release_update!(release.new(developer.id)), 'maintainer, any release'
    assert_not RepoPolicy.new(@users.fetch(TeamRole::MEMBER), repo).release_update!(release.new(@users.fetch(TeamRole::MEMBER).id)),
               'viewer, own release'
  end

  # Wiki pages: Repo Maintainer edits and deletes every page, a Repo Developer
  # only the pages they created (WikiPolicy passes the creator block)
  test 'editing a wiki page is for maintainers, or the creator among developers' do
    repo = build_repo(team: @team)
    developer = @users.fetch(TeamRole::DEVELOPER)

    assert RepoPolicy.new(developer, repo).update_wiki! { true }, 'developer, own page'
    assert_not RepoPolicy.new(developer, repo).update_wiki! { false }, "developer, somebody else's page"
    assert RepoPolicy.new(developer, repo).destroy_wiki! { true }, 'developer, own page'
    assert_not RepoPolicy.new(developer, repo).destroy_wiki! { false }, "developer, somebody else's page"
    assert RepoPolicy.new(@users.fetch(TeamRole::MAINTAINER), repo).update_wiki! { false }, 'maintainer, any page'
    assert_not RepoPolicy.new(@users.fetch(TeamRole::MEMBER), repo).update_wiki! { true }, 'viewer, own page'
  end

  # Comments: whoever reads may comment; deleting a comment is for Repo
  # Maintainer, or its author (CommentPolicy passes the author block)
  test 'deleting a comment is for maintainers, or the author' do
    repo = build_repo(team: @team)
    member = @users.fetch(TeamRole::MEMBER)

    assert RepoPolicy.new(member, repo).destroy_comment! { true }, 'author'
    assert_not RepoPolicy.new(member, repo).destroy_comment! { false }, "somebody else's comment"
    assert_not RepoPolicy.new(@users.fetch(TeamRole::DEVELOPER), repo).destroy_comment! { false }, 'developer'
    assert RepoPolicy.new(@users.fetch(TeamRole::MAINTAINER), repo).destroy_comment!, 'maintainer, any comment'
  end

  # A member of the team without any team ticket bit files and reads the
  # tickets of the repository through its repository role (Repo Developer);
  # linking one stays Repo Maintainer's
  test 'a member without the team ticket bits acts on the tickets by the repository role' do
    repo = build_repo(team: @team)
    user = build_user
    join(user, @team, custom_role({}, repo_access_level: RepoMember::DEVELOPER))

    assert allowed?(user, repo, :create_ticket)
    assert allowed?(user, repo, :read_ticket)
    assert allowed?(user, repo, :update_ticket)
    assert_not allowed?(user, repo, :bind_ticket)
    assert allowed?(@users.fetch(TeamRole::MAINTAINER), repo, :bind_ticket), 'Repo Maintainer links and unlinks'
  end
end
