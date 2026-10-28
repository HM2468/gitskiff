# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# RepoMemberPolicy: admins manage members up to admin, only owners hand out
# or take away ownership.
class RepoMemberPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @repo = build_repo(owner: build_user)
    @repo_owner = build_user.tap { |user| grant(user, @repo, :owner) }
    @admin = build_user.tap { |user| grant(user, @repo, :admin) }
    @maintainer = build_user.tap { |user| grant(user, @repo, :maintainer) }
  end

  def new_member(level)
    RepoMember.new(id: next_policy_id, repo: @repo, user: build_user, access_level: level)
  end

  # A saved row at level, optionally being changed to new_level
  def existing_member(level, new_level = nil)
    new_member(level).tap do |member|
      member.clear_changes_information
      member.access_level = new_level if new_level
    end
  end

  test 'adding members up to admin needs admin, adding an owner needs ownership' do
    %i[reader developer maintainer admin].each do |level|
      assert allowed?(@admin, new_member(level), :create), "admin adds #{level}"
      assert_not allowed?(@maintainer, new_member(level), :create), "maintainer adds #{level}"
    end
    assert_not allowed?(@admin, new_member(:owner), :create)
    assert allowed?(@repo_owner, new_member(:owner), :create)
  end

  test 'promoting to owner needs ownership' do
    assert allowed?(@admin, existing_member(:developer, :admin), :update)
    assert_not allowed?(@admin, existing_member(:developer, :owner), :update)
    assert allowed?(@repo_owner, existing_member(:developer, :owner), :update)
  end

  test 'removing a member needs admin, removing an owner needs ownership' do
    assert allowed?(@admin, existing_member(:developer), :destroy)
    assert_not allowed?(@maintainer, existing_member(:developer), :destroy)
    assert_not allowed?(@admin, existing_member(:owner), :destroy)
    assert allowed?(@repo_owner, existing_member(:owner), :destroy)
  end

  test 'nobody without repo access manages members' do
    outsider = build_user

    assert_not allowed?(outsider, new_member(:reader), :create)
    assert_not allowed?(outsider, existing_member(:reader, :developer), :update)
    assert_not allowed?(outsider, existing_member(:reader), :destroy)
    assert_not allowed?(nil, new_member(:reader), :create)
  end
end
