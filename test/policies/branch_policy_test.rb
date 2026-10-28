# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# BranchPolicy: deleting and updating branches by repo access, default
# branch, import state and branch protection.
class BranchPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  Repository = Struct.new(:default_branch) do
    def has_visible_content? = true
  end

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @manager = build_user.tap { |user| join(user, @team, TeamRole::MANAGER) }
    @developer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    @member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @repo = build_repo(team: @team)
    repository = Repository.new('main')
    @repo.define_singleton_method(:repository) { repository }
  end

  # protection: 'none' / 'protected' / 'readonly'; can_push: what the
  # branch's protection policy answers for user_can_push?
  def branch_policy(user, name, protection: 'none', can_push: false)
    @repo.define_singleton_method(:effective_branch_protection_state) { |_name| protection }
    branch = Branch.new(id: next_policy_id, repo: @repo, name:)
    protection_policy = Struct.new(:can_push) { def user_can_push?(_user) = can_push }.new(can_push)
    BranchPolicy.new(user, branch).tap do |policy|
      policy.define_singleton_method(:branch_protection_policy) { protection_policy }
    end
  end

  test 'a developer deletes an unprotected feature branch, a member does not' do
    assert branch_policy(@developer, 'feature').destroy?
    assert_not branch_policy(@member, 'feature').destroy?
    assert_not branch_policy(nil, 'feature').destroy?
  end

  test 'nobody deletes the default branch' do
    [ @owner, @manager, @developer ].each do |user|
      assert_not branch_policy(user, 'main').destroy?, user.username
      assert_not branch_policy(user, 'main').multiple_destroy?, user.username
      assert_not branch_policy(user, 'main').set_default_branch?, user.username
    end
  end

  test 'nobody deletes a read-only branch' do
    [ @owner, @manager, @developer ].each do |user|
      assert_not branch_policy(user, 'release', protection: 'readonly', can_push: true).destroy?, user.username
    end
    assert_not branch_policy(@owner, 'release', protection: 'readonly').multiple_destroy?
  end

  test 'a protected branch is deleted only by those its policy lets push' do
    assert_not branch_policy(@developer, 'release', protection: 'protected', can_push: false).destroy?
    assert branch_policy(@developer, 'release', protection: 'protected', can_push: true).destroy?
  end

  test 'branches are not deleted while the repo is importing' do
    @repo.import_url = 'https://example.com/source.git'
    # The import state lives in Rails.cache (RepoImport#in_fetch)
    @repo.define_singleton_method(:in_fetch) { true }

    assert_not branch_policy(@owner, 'feature').destroy?
    assert_not branch_policy(@owner, 'feature').set_default_branch?
  end

  test 'repo admins update any branch, developers only unprotected ones' do
    assert branch_policy(@manager, 'release', protection: 'protected').update?
    assert branch_policy(@developer, 'feature').update?
    assert_not branch_policy(@developer, 'release', protection: 'protected').update?
    assert_not branch_policy(@developer, 'release', protection: 'readonly').update?
    assert_not branch_policy(@member, 'feature').update?
  end

  test 'only repo admins change the default branch or branch attributes' do
    assert branch_policy(@manager, 'feature').set_default_branch?
    assert branch_policy(@manager, 'feature').set_attribute?
    assert branch_policy(@manager, 'feature').multiple_destroy?
    assert_not branch_policy(@developer, 'feature').set_default_branch?
    assert_not branch_policy(@developer, 'feature').set_attribute?
    assert_not branch_policy(@developer, 'feature').multiple_destroy?
  end
end
