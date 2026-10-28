# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# RepoPolicy (with its ticket / pull request / wiki concerns): team repos per
# builtin role and visibility, personal repos, and explicit repo_members
# grants. Team repos ask TeamPolicy first and the repo access level second.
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
  DEVELOPER = READ + %i[push_code release_update create_pull_request update_pull_request merge_pull_request
                        create_ticket update_ticket update_ticket_main write_wiki destroy_wiki]
  # Issues need repo write access, which member / contractor (Reader) lack
  MEMBER = READ + %i[create_pull_request write_wiki]

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @users = { TeamRole::OWNER => @owner }
    [ TeamRole::MANAGER, TeamRole::DEVELOPER, TeamRole::MEMBER, TeamRole::CONTRACTOR ].each do |ident|
      @users[ident] = build_user.tap { |user| join(user, @team, ident) }
    end
  end

  test 'private team repo matrix' do
    repo = build_repo(team: @team)
    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::DEVELOPER => DEVELOPER,
      TeamRole::MEMBER => MEMBER, TeamRole::CONTRACTOR => READ
    }

    expected.each do |ident, actions|
      assert_equal actions.sort, allowed_actions(@users.fetch(ident), repo, ACTIONS).sort, "#{ident} on a private team repo"
    end
    assert_empty allowed_actions(build_user, repo, ACTIONS), 'non-member on a private team repo'
  end

  # Anyone signed in may read, comment and open pull requests; issues and
  # everything else still follow the role
  test 'public team repo matrix' do
    repo = build_repo(team: @team, visibility: 'public')
    public_contribution = READ + %i[create_pull_request]
    expected = {
      TeamRole::OWNER => OWNER, TeamRole::MANAGER => MANAGER, TeamRole::DEVELOPER => DEVELOPER,
      TeamRole::MEMBER => MEMBER, TeamRole::CONTRACTOR => public_contribution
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
      TeamRole::DEVELOPER => RepoMember::DEVELOPER,
      TeamRole::MEMBER => RepoMember::READER,
      TeamRole::CONTRACTOR => RepoMember::READER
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
end
