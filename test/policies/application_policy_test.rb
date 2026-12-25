# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# The mechanics every policy inherits from ApplicationPolicy: predicates
# derived from bang methods, the blocked-user and super-admin interrupts,
# and the archived-repo interceptor.
class ApplicationPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @repo = build_repo(team: @team)
  end

  test 'a predicate is false where its bang method raises a denial' do
    outsider = build_user

    assert_raises(Pundit::OutOfTeam) { TeamPolicy.new(outsider, @team).read_ticket! }
    assert_not allowed?(outsider, @team, :read_ticket)
  end

  test 'an undefined action is denied rather than raising' do
    assert_not allowed?(@owner, @team, :no_such_action)
    assert_not allowed?(@owner, @repo, :no_such_action)
  end

  test 'an inactive team member is denied even with the owner role' do
    locked = build_user
    join(locked, @team, TeamRole::OWNER, active: false)

    assert_raises(Pundit::UnActiveMemberError) { TeamPolicy.new(locked, @team).create_repo! }
    assert_not allowed?(locked, @repo, :read)
  end

  test 'a blocked user is denied everything, public repos included' do
    blocked = build_user(blocked: true)
    join(blocked, @team, TeamRole::OWNER)
    public_repo = build_repo(team: @team, visibility: 'public')

    assert_not allowed?(blocked, @team, :create_repo)
    assert_not allowed?(blocked, @repo, :read)
    assert_not allowed?(blocked, public_repo, :read)
  end

  # A super admin holds the teams admin panel, which is instance-wide team
  # authority: with no membership row and no owner change they act as every
  # team's owner (User#team_role answers the system OWNER role for a team
  # admin, Team#danger_zone_allowed? lets one remove the team). The authority
  # is the panel's, not the role bit's: a blocked super admin is a stranger.
  test 'a super admin acts as every team owner without a membership' do
    super_admin = build_user(super_admin: true)

    assert_equal TeamRole::OWNER, super_admin.team_role(@team).ident
    assert allowed?(super_admin, @team, :read_ticket)
    assert allowed?(super_admin, @team, :remove_team)
    assert allowed?(super_admin, @repo, :read)

    blocked_admin = build_user(super_admin: true, blocked: true)
    assert_not allowed?(blocked_admin, @team, :read_ticket)
    assert_not allowed?(blocked_admin, @repo, :read)
  end

  # PunditCan#can! enters through call_checked: the same guards raise instead
  # of answering false
  test 'the bang entry point raises for blocked users and archived writes' do
    blocked = build_user(blocked: true)
    join(blocked, @team, TeamRole::OWNER)
    archived = build_repo(team: @team, archived: true)

    assert_raises(Pundit::UserBlockedError) { RepoPolicy.new(blocked, @repo).call_checked(:read!) }
    assert_raises(Pundit::InterceptorError) { RepoPolicy.new(@owner, archived).call_checked(:create_ticket!) }
    assert RepoPolicy.new(@owner, archived).call_checked(:read!)
  end

  test 'an archived repo refuses writes, also to its owner, but stays readable' do
    archived = build_repo(team: @team, archived: true)

    assert allowed?(@owner, archived, :read)
    assert allowed?(@owner, archived, :read_pull_request)
    %i[push_code create_pull_request merge_pull_request close_pull_request update_pull_request review
       create_ticket release_update].each do |action|
      assert_not allowed?(@owner, archived, action), "#{action} on an archived repo"
    end
  end

  test 'the archive interceptor covers the write actions of tickets and comments' do
    archived = build_repo(team: @team, archived: true)
    ticket = build_ticket(author: @owner, team: @team, repo: archived)
    comment = Comment.new(target: ticket, author: @owner)

    assert_raises(Pundit::InterceptorError) { Interceptors::RepoArchiveService.new(ticket, :update!).intercept! }
    assert_raises(Pundit::InterceptorError) { Interceptors::RepoArchiveService.new(comment, :destroy!).intercept! }
    assert_nil Interceptors::RepoArchiveService.new(ticket, :read!).intercept!
    assert_nil Interceptors::RepoArchiveService.new(@repo, :push_code!).intercept!, 'repo is not archived'
    assert_not allowed?(@owner, ticket, :update)
    assert allowed?(@owner, ticket, :read)

    # A team ticket without a repository is the team's: archiving freezes nothing of it
    unbound = build_ticket(author: @owner, team: @team)
    assert_nil Interceptors::RepoArchiveService.new(unbound, :update!).intercept!
    assert_nil Interceptors::RepoArchiveService.new(Comment.new(target: unbound, author: @owner), :destroy!).intercept!
  end
end
