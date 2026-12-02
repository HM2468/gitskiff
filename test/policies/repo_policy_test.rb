# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# RepoPolicy (with its ticket / pull request / wiki concerns): team repos per
# builtin role and visibility, personal repos, and explicit repo_members
# grants. Team repos ask TeamPolicy first and the repo access level second —
# except pull requests, which follow the access level alone (there are no
# team role pull request bits).
class RepoPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  ACTIONS = %i[
    read download_code push_code setting webhook deploy_key lfs open_source destroy release_update
    read_pull_request create_pull_request update_pull_request merge_pull_request close_pull_request
    read_ticket create_ticket update_ticket update_ticket_main destroy_ticket
    read_wiki write_wiki destroy_wiki admin_wiki create_comment destroy_comment
  ].freeze

  READ = %i[read download_code read_pull_request read_ticket read_wiki create_comment].freeze

  OWNER = ACTIONS
  MANAGER = ACTIONS - %i[open_source]
  # Editing / closing others' pull requests needs Maintainer (30); the team
  # developer role maps to Developer (20)
  DEVELOPER = READ + %i[push_code release_update create_pull_request merge_pull_request
                        create_ticket update_ticket update_ticket_main write_wiki destroy_wiki]
  # The maintainer role derives 30: the developer actions plus editing and
  # closing others' pull requests — no settings, webhook, deploy keys or LFS
  MAINTAINER = DEVELOPER + %i[update_pull_request close_pull_request]
  # Opening pull requests and tickets needs repo write access, which member
  # (Viewer) lacks
  MEMBER = READ + %i[write_wiki]
  # The contractor role has no repo bit: on a private team repo it is no
  # repository member. Only the team's tickets bound to the repo stay readable
  # — a ticket is the team's, not the repository's — while the wiki needs the
  # repository itself
  CONTRACTOR = %i[read_ticket].freeze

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
    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::MAINTAINER => MAINTAINER,
      TeamRole::DEVELOPER => DEVELOPER, TeamRole::MEMBER => MEMBER, TeamRole::CONTRACTOR => CONTRACTOR
    }

    expected.each do |ident, actions|
      assert_equal actions.sort, allowed_actions(@users.fetch(ident), repo, ACTIONS).sort, "#{ident} on a private team repo"
    end
    assert_empty allowed_actions(build_user, repo, ACTIONS), 'non-member on a private team repo'
  end

  # A wiki read bit without a repo read bit opens no wiki of a private team
  # repo — the contractor, or a custom role of that shape; public repos are
  # readable by everyone anyway
  test 'reading a private wiki needs the repository, not just the wiki bit' do
    wiki_reader = build_user.tap do |user|
      join(user, @team, custom_role('general' => { 'wiki' => %w[read] }, 'global' => { 'wiki' => %w[read] }))
    end

    assert_not allowed?(wiki_reader, build_repo(team: @team), :read_wiki)
    assert allowed?(wiki_reader, build_repo(team: @team, visibility: 'public'), :read_wiki)
    assert_not allowed?(@users.fetch(TeamRole::CONTRACTOR), build_repo(team: @team), :read_wiki)
  end

  # Anyone signed in may read, comment and open pull requests; tickets and
  # everything else still follow the role
  test 'public team repo matrix' do
    repo = build_repo(team: @team, visibility: 'public')
    public_contribution = READ + %i[create_pull_request]
    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::MAINTAINER => MAINTAINER,
      TeamRole::DEVELOPER => DEVELOPER, TeamRole::MEMBER => MEMBER + %i[create_pull_request],
      TeamRole::CONTRACTOR => public_contribution
    }

    expected.each do |ident, actions|
      assert_equal actions.sort, allowed_actions(@users.fetch(ident), repo, ACTIONS).sort, "#{ident} on a public team repo"
    end
    assert_equal public_contribution.sort, allowed_actions(build_user, repo, ACTIONS).sort, 'non-member on a public team repo'
  end

  test 'repo access derived from the team role follows docs/repo_permissions.md' do
    repo = build_repo(team: @team)
    expected = {
      TeamRole::OWNER => RepoMember::OWNER, # the team owner owns the namespace
      TeamRole::MANAGER => RepoMember::ADMIN,
      TeamRole::MAINTAINER => RepoMember::MAINTAINER,
      TeamRole::DEVELOPER => RepoMember::DEVELOPER,
      TeamRole::MEMBER => RepoMember::READER,
      TeamRole::CONTRACTOR => 0 # no repo bit: not a repository member
    }

    expected.each do |ident, level|
      assert_equal level, @users.fetch(ident).repo_access_level(repo), ident
    end
  end

  test 'a repo_members admin grant opens the settings to a team developer' do
    repo = build_repo(team: @team)
    developer = @users.fetch(TeamRole::DEVELOPER)
    promoted = build_user
    join(promoted, @team, TeamRole::DEVELOPER)
    grant(promoted, repo, :admin)

    assert_not allowed?(developer, repo, :setting)
    assert allowed?(promoted, repo, :setting)
    assert allowed?(promoted, repo, :destroy_comment)
    assert_not allowed?(promoted, repo, :destroy), 'deleting stays with the team destroy bit'
    assert_not allowed?(promoted, repo, :open_source), 'visibility stays with the repo owner'
  end

  test 'a personal repo belongs to its owner' do
    owner = build_user
    repo = build_repo(owner:)

    assert_equal ACTIONS.sort, allowed_actions(owner, repo, ACTIONS).sort
    assert_empty allowed_actions(build_user, repo, ACTIONS), 'other users on a private personal repo'
  end

  test 'repo_members grants on a personal repo' do
    repo = build_repo(owner: build_user)
    reader = build_user
    grant(reader, repo, :reader)
    developer = build_user
    grant(developer, repo, :developer)
    admin = build_user
    grant(admin, repo, :admin)

    assert_equal %i[read download_code read_pull_request create_comment],
                 allowed_actions(reader, repo, %i[read download_code read_pull_request create_comment push_code])
    assert allowed?(developer, repo, :push_code)
    assert allowed?(developer, repo, :merge_pull_request)
    assert_not allowed?(developer, repo, :setting)
    assert allowed?(admin, repo, :setting)
    assert allowed?(admin, repo, :close_pull_request)
    assert_not allowed?(admin, repo, :destroy), 'only the owner deletes'
    assert_not allowed?(admin, repo, :open_source), 'only the owner changes visibility'
  end

  test 'a public personal repo is readable by everyone and writable by nobody else' do
    repo = build_repo(owner: build_user, visibility: 'public')
    visitor = build_user

    assert allowed?(visitor, repo, :read)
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

  test 'merging into an unprotected branch needs write access only' do
    repo = build_repo(team: @team)
    member_with_write = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    grant(member_with_write, repo, :developer)

    assert allowed?(@users.fetch(TeamRole::DEVELOPER), repo, :merge_pull_request)
    assert allowed?(member_with_write, repo, :merge_pull_request), 'a member granted developer on the repo'
    assert_not allowed?(@users.fetch(TeamRole::MEMBER), repo, :merge_pull_request), 'read access'
  end

  test 'maintainers edit and close pull requests, developers do not' do
    personal = build_repo(owner: build_user)
    maintainer = build_user.tap { |user| grant(user, personal, :maintainer) }
    developer = build_user.tap { |user| grant(user, personal, :developer) }
    team_repo = build_repo(team: @team)
    team_maintainer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    grant(team_maintainer, team_repo, :maintainer)

    %i[update_pull_request close_pull_request merge_pull_request].each do |action|
      assert allowed?(maintainer, personal, action), "maintainer #{action}"
      assert allowed?(team_maintainer, team_repo, action), "team developer granted maintainer #{action}"
    end
    assert_not allowed?(developer, personal, :update_pull_request)
    assert_not allowed?(developer, personal, :close_pull_request)
    assert_not allowed?(maintainer, personal, :setting), 'settings stay with admin'
  end

  # An outside collaborator of a private team repo acts by the granted repo
  # role; team-wide powers (deleting the repo) stay with the team
  test 'an outside collaborator acts by their repo grant' do
    repo = build_repo(team: @team)
    reader = build_user.tap { |user| grant(user, repo, :reader) }
    developer = build_user.tap { |user| grant(user, repo, :developer) }
    admin = build_user.tap { |user| grant(user, repo, :admin) }

    assert_equal %i[read download_code read_pull_request read_ticket read_wiki create_comment].sort,
                 allowed_actions(reader, repo, ACTIONS).sort
    assert_equal (READ + %i[push_code release_update create_pull_request merge_pull_request create_ticket
                            update_ticket update_ticket_main write_wiki]).sort,
                 allowed_actions(developer, repo, ACTIONS).sort
    assert allowed?(admin, repo, :setting)
    assert allowed?(admin, repo, :destroy_ticket)
    assert allowed?(admin, repo, :close_pull_request)
    assert_not allowed?(admin, repo, :destroy), 'deleting stays with the team destroy bit'
    assert_not allowed?(admin, repo, :open_source), 'visibility stays with the repo owner'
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

  # The team role has no pull request bits: a custom role reads, opens, merges,
  # edits and closes pull requests by the repo level its bits derive, nothing else
  test 'pull request actions follow the access level of a custom role' do
    repo = build_repo(team: @team)
    reader = build_user.tap { |user| join(user, @team, custom_role('general' => { 'repo' => %w[read] }, 'global' => { 'repo' => %w[read] })) }
    developer = build_user.tap { |user| join(user, @team, custom_role('general' => { 'repo' => %w[read push] }, 'global' => { 'repo' => %w[read push] })) }
    maintainer = build_user.tap { |user| join(user, @team, custom_role('general' => { 'repo' => %w[read push] }, 'global' => { 'repo' => %w[read push maintain] })) }
    pr_actions = %i[read_pull_request create_pull_request update_pull_request merge_pull_request close_pull_request]

    assert_equal %i[read_pull_request], allowed_actions(reader, repo, pr_actions), 'Viewer'
    assert_equal %i[read_pull_request create_pull_request merge_pull_request].sort, allowed_actions(developer, repo, pr_actions).sort, 'Developer'
    assert_equal pr_actions.sort, allowed_actions(maintainer, repo, pr_actions).sort, 'Maintainer'
  end

  test 'a member locked by the team gets nothing, grant or not' do
    repo = build_repo(team: @team)
    locked = build_user
    join(locked, @team, TeamRole::MANAGER, active: false)
    grant(locked, repo, :admin)

    assert_empty allowed_actions(locked, repo, ACTIONS)
  end
end
