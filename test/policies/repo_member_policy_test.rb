# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# RepoMemberPolicy: an Admin (Repo Admin and above) manages the members below
# Admin — granting up to Repo Maintainer — while an Owner grants any level.
# Ownership is granted by an owner or a super admin; an existing owner record
# changes only by that owner's own hand or a super admin's.
class RepoMemberPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @repo = build_repo(owner: build_user)
    @repo_owner = build_user.tap { |user| grant(user, @repo, :owner) }
    @other_owner = build_user.tap { |user| grant(user, @repo, :owner) }
    @admin = build_user.tap { |user| grant(user, @repo, :admin) }
    @maintainer = build_user.tap { |user| grant(user, @repo, :maintainer) }
    @super_admin = build_user(super_admin: true)
  end

  def new_member(level, user: build_user)
    RepoMember.new(id: next_policy_id, repo: @repo, user:, access_level: level)
  end

  # A saved row at level, optionally being changed to new_level
  def existing_member(level, new_level = nil, user: build_user)
    new_member(level, user:).tap do |member|
      member.clear_changes_information
      member.access_level = new_level if new_level
    end
  end

  # The grant ceiling: an Admin grants up to Repo Maintainer, an Owner any level
  test 'admins add members up to maintainer, owners any level, maintainers none' do
    %i[reader developer maintainer].each do |level|
      assert allowed?(@admin, new_member(level), :create), "admin adds #{level}"
      assert allowed?(@repo_owner, new_member(level), :create), "owner adds #{level}"
      assert_not allowed?(@maintainer, new_member(level), :create), "maintainer adds #{level}"
    end
    assert_not allowed?(@admin, new_member(:admin), :create), 'admin cannot hand out admin'
    assert allowed?(@repo_owner, new_member(:admin), :create), 'owner adds admin'
  end

  # The ceiling holds both ways: an Admin changes and removes only records
  # below Admin, within Repo Maintainer; an Admin record is the Owner's (or
  # its holder's own)
  test 'admins change and remove members below admin' do
    assert allowed?(@admin, existing_member(:developer, :maintainer), :update)
    assert_not allowed?(@admin, existing_member(:developer, :admin), :update), 'raising to admin is above the ceiling'
    assert_not allowed?(@admin, existing_member(:admin, :reader), :update), 'an admin does not demote a fellow admin'
    assert allowed?(@admin, existing_member(:developer), :destroy)
    assert_not allowed?(@admin, existing_member(:admin), :destroy), 'an admin does not remove a fellow admin'
    own = existing_member(:admin, user: @admin)
    assert allowed?(@admin, own, :destroy), 'an admin may leave'
    assert allowed?(@repo_owner, existing_member(:admin, :reader), :update), 'the owner demotes an admin'
    assert allowed?(@repo_owner, existing_member(:admin), :destroy), 'the owner removes an admin'
    assert allowed?(@repo_owner, existing_member(:developer, :admin), :update), 'owner raises to admin'
    assert_not allowed?(@maintainer, existing_member(:developer, :reader), :update)
    assert_not allowed?(@maintainer, existing_member(:developer), :destroy)
  end

  test 'ownership is granted by an owner or a super admin' do
    assert_not allowed?(@admin, new_member(:owner), :create)
    assert_not allowed?(@admin, existing_member(:developer, :owner), :update)
    assert allowed?(@repo_owner, new_member(:owner), :create)
    assert allowed?(@repo_owner, existing_member(:developer, :owner), :update)
    assert allowed?(@super_admin, new_member(:owner), :create)
    assert allowed?(@super_admin, existing_member(:developer, :owner), :update)
  end

  test 'an admin neither demotes nor removes an owner' do
    owner_record = -> { existing_member(:owner, nil, user: @repo_owner) }

    %i[admin maintainer developer reader].each do |level|
      assert_not allowed?(@admin, existing_member(:owner, level, user: @repo_owner), :update), "admin demotes to #{level}"
    end
    assert_not allowed?(@admin, owner_record.call, :destroy)
  end

  test 'an owner record changes only by that owner or a super admin' do
    assert allowed?(@repo_owner, existing_member(:owner, :admin, user: @repo_owner), :update), 'owner steps down'
    assert allowed?(@repo_owner, existing_member(:owner, nil, user: @repo_owner), :destroy), 'owner leaves'
    assert_not allowed?(@other_owner, existing_member(:owner, :admin, user: @repo_owner), :update), 'another owner'
    assert_not allowed?(@other_owner, existing_member(:owner, nil, user: @repo_owner), :destroy), 'another owner'
    assert allowed?(@super_admin, existing_member(:owner, :developer, user: @repo_owner), :update)
    assert allowed?(@super_admin, existing_member(:owner, nil, user: @repo_owner), :destroy)
  end

  test 'nobody without repo access manages members' do
    outsider = build_user

    assert_not allowed?(outsider, new_member(:reader), :create)
    assert_not allowed?(outsider, existing_member(:reader, :developer), :update)
    assert_not allowed?(outsider, existing_member(:reader), :destroy)
    assert_not allowed?(nil, new_member(:reader), :create)
    assert_not allowed?(nil, existing_member(:owner, :reader), :update)
  end
end
