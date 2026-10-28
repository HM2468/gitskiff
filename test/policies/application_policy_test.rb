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

    assert_raises(Pundit::UnActiveMemberError) { TeamPolicy.new(locked, @team).read_repo! }
    assert_not allowed?(locked, @repo, :read)
  end

  test 'a blocked user is denied everything, public repos included' do
    blocked = build_user(blocked: true)
    join(blocked, @team, TeamRole::OWNER)
    public_repo = build_repo(team: @team, visibility: 'public')

    assert_not allowed?(blocked, @team, :read_repo)
    assert_not allowed?(blocked, @repo, :read)
    assert_not allowed?(blocked, public_repo, :read)
  end

  # is_admin! only short-circuits when INTERNAL_RAILS is set, which nothing
  # in the repository sets: a super admin outside the team gets no team or
  # repo access through the policies by default.
  test 'the super admin shortcut needs INTERNAL_RAILS' do
    super_admin = build_user(super_admin: true)

    with_internal_rails(nil) do
      assert_not allowed?(super_admin, @team, :read_ticket)
    end
    with_internal_rails('1') do
      assert allowed?(super_admin, @team, :read_ticket)
      # TeamPolicy excludes these two from the shortcut
      assert_not allowed?(super_admin, @team, :remove_team)
      assert_not allowed?(super_admin, @team, :push_repo)
    end
  end

  test 'an archived repo refuses writes, also to its owner, but stays readable' do
    archived = build_repo(team: @team, archived: true)

    assert allowed?(@owner, archived, :read)
    assert allowed?(@owner, archived, :read_pull_request)
    %i[push_code create_pull_request merge_pull_request close_pull_request write_wiki destroy_wiki
       create_ticket release_update].each do |action|
      assert_not allowed?(@owner, archived, action), "#{action} on an archived repo"
    end
  end

  test 'the archive interceptor covers the write actions of tickets and comments' do
    archived = build_repo(team: @team, archived: true)
    ticket = build_ticket(author: @owner, team: @team, repo: archived)

    assert_raises(Pundit::InterceptorError) { Interceptors::RepoArchiveService.new(ticket, :update!).intercept! }
    assert_nil Interceptors::RepoArchiveService.new(ticket, :read!).intercept!
    assert_nil Interceptors::RepoArchiveService.new(@repo, :push_code!).intercept!, 'repo is not archived'
    assert_not allowed?(@owner, ticket, :update)
    assert allowed?(@owner, ticket, :read)
  end

  private

  def with_internal_rails(value)
    previous = ENV['INTERNAL_RAILS']
    value.nil? ? ENV.delete('INTERNAL_RAILS') : ENV['INTERNAL_RAILS'] = value
    yield
  ensure
    previous.nil? ? ENV.delete('INTERNAL_RAILS') : ENV['INTERNAL_RAILS'] = previous
  end
end
