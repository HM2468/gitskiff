# frozen_string_literal: true

require 'test_helper'
require_relative '../policies/policy_test_helper'

# WikiEntry#can_read? / #can_write? and WikiSpace#can? for team knowledge
# bases: the team's global wiki bits open every entry, private ones included
# (the same rule as TeamPolicy::Scope#resolve_wiki_entries for the lists);
# the entry's own level and grants decide for everyone else.
class WikiEntryTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @creator = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @contractor = build_user.tap { |user| join(user, @team, TeamRole::CONTRACTOR) }
  end

  def entry(level = WikiEntry::NO_AUTH_AND_NO_AUTH)
    WikiEntry.new(id: next_policy_id, team: @team, team_id: @team.id, creator_id: @creator.id,
                  entry_type: 'Folder', name: 'itest entry', public: level)
  end

  test 'a private entry opens to the global wiki bits' do
    private_entry = entry

    assert private_entry.can_read?(@member), 'global wiki read'
    assert private_entry.can_write?(@member), 'global wiki update'
    assert private_entry.can_read?(@contractor), 'global wiki read'
    assert_not private_entry.can_write?(@contractor), 'no wiki update bit'
    assert private_entry.can_write?(@creator), 'creator'
  end

  test 'outside the team only the entry level counts' do
    outsider = build_user

    assert_not entry.can_read?(outsider)
    assert_not entry.can_read?(nil)
    assert entry(WikiEntry::PUBLIC_READ).can_read?(outsider)
    assert entry(WikiEntry::PUBLIC_READ).can_read?(nil)
    assert_not entry(WikiEntry::PUBLIC_READ).can_write?(outsider)
  end

  test 'a member locked by the team loses the global wiki bits' do
    locked = build_user
    join(locked, @team, TeamRole::MANAGER, active: false)

    assert_not entry.can_read?(locked)
    assert_not entry.can_write?(locked)
  end

  test 'a knowledge base space answers through its entry and the global wiki bits' do
    space_entry = entry
    space = WikiSpace.new(id: next_policy_id, team: @team, team_id: @team.id, creator_id: @creator.id)
    space.define_singleton_method(:repo_wiki?) { false }
    space.define_singleton_method(:wiki_entry) { space_entry }

    assert space.can?(:read, @member)
    assert space.can?(:write, @member)
    assert space.can?(:read, @contractor)
    assert_not space.can?(:write, @contractor)
    assert_not space.can?(:read, build_user)
  end
end
