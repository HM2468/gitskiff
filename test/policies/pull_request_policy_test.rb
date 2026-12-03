# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# PullRequestPolicy and DiffPositionPolicy: editing a pull request (author or
# Repo Maintainer and above), merging by target branch protection, resolving
# review threads.
class PullRequestPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @manager = build_user.tap { |user| join(user, @team, TeamRole::MANAGER) }
    @developer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    @member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @repo = build_repo(team: @team)
  end

  test 'the author or a repo maintainer edits the pull request' do
    pull = build_pull_request(repo: @repo, author: @member)

    assert allowed?(@member, pull, :update), 'author'
    assert allowed?(@manager, pull, :update), 'Repo Admin'
    assert allowed?(@owner, pull, :update), 'repo owner'
    assert_not allowed?(@developer, pull, :update), 'Repo Developer edits only their own'
    assert_not allowed?(build_user, pull, :update), 'non-member'
    assert_not allowed?(nil, pull, :update)
  end

  test 'an author who lost access to the repo can no longer edit' do
    author = build_user
    pull = build_pull_request(repo: @repo, author:)

    assert_not allowed?(author, pull, :update)
  end

  test 'merging into an unprotected branch follows the repo' do
    pull = build_pull_request(repo: @repo, author: @member)

    assert allowed?(@developer, pull, :merge)
    assert allowed?(@developer, pull, :accept_pr)
    assert_not allowed?(@member, pull, :merge)
    assert_not allowed?(build_user, pull, :merge)
  end

  test 'a protected target branch leaves merging to its protection policy' do
    allowed_pull = build_pull_request(repo: @repo, author: @member, protection: 'protected', can_merge: true)
    denied_pull = build_pull_request(repo: @repo, author: @member, protection: 'protected', can_merge: false)

    assert allowed?(@member, allowed_pull, :merge), 'the policy may let anyone in'
    assert_not allowed?(@owner, denied_pull, :merge), 'the policy may keep the owner out'
  end

  test 'nobody merges into a read-only branch' do
    pull = build_pull_request(repo: @repo, author: @member, protection: 'readonly', can_merge: true)

    [ @owner, @manager, @developer ].each { |user| assert_not allowed?(user, pull, :merge) }
  end

  test 'reading and commenting follow the repo' do
    pull = build_pull_request(repo: @repo, author: @member)
    public_pull = build_pull_request(repo: build_repo(team: @team, visibility: 'public'), author: @member)

    assert allowed?(@member, pull, :read)
    assert allowed?(@member, pull, :create_comment)
    assert_not allowed?(build_user, pull, :read)
    assert allowed?(build_user, public_pull, :create_comment)
    assert_not allowed?(nil, public_pull, :create_comment)
  end

  test 'a review thread is resolved by its author or by whoever edits the pull request' do
    pull = build_pull_request(repo: @repo, author: @member)
    reviewer = @developer
    thread = DiffPosition.new(id: next_policy_id, pull_request: pull, author_id: reviewer.id)
    other = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }

    assert allowed?(reviewer, thread, :resolve), 'thread author'
    assert allowed?(@member, thread, :resolve), 'pull request author'
    assert allowed?(@manager, thread, :resolve), 'whoever edits the pull request (Repo Maintainer and above)'
    assert_not allowed?(other, thread, :resolve)
    assert_not allowed?(nil, thread, :resolve)
  end
end
