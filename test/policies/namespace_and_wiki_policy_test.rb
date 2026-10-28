# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# NamespacePolicy (personal namespaces answer for their owner, team
# namespaces delegate to TeamPolicy) and the wiki policies (repo wikis
# follow the repo, team knowledge bases the team's wiki bits with the
# creator as "related to me").
class NamespaceAndWikiPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
    @developer = build_user.tap { |user| join(user, @team, TeamRole::DEVELOPER) }
    @member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }
    @contractor = build_user.tap { |user| join(user, @team, TeamRole::CONTRACTOR) }
  end

  test 'a personal namespace accepts repos only from its owner' do
    owner = build_user
    namespace = Namespace.new(id: next_policy_id, kind: 'user', entity_id: owner.id, owner:)

    assert allowed?(owner, namespace, :create_repo)
    assert_not allowed?(build_user, namespace, :create_repo)
    assert_not allowed?(owner, namespace, :read_ticket), 'no team permissions on a personal namespace'
  end

  test 'a team namespace answers like the team' do
    namespace = Namespace.new(id: next_policy_id, kind: 'team', entity_id: @team.id, team: @team, owner: @owner)

    assert allowed?(@developer, namespace, :create_repo)
    assert_not allowed?(@member, namespace, :create_repo)
    assert allowed?(@member, namespace, :read_ticket)
    assert_not allowed?(build_user, namespace, :read_ticket)
  end

  # Knowledge base without per-entry settings (no wiki_entry): the creator is
  # "related to me" for the local wiki bits
  def knowledge_base(creator:, all_public: false)
    WikiSpace.new(id: next_policy_id, team: @team, team_id: @team.id, creator_id: creator.id).tap do |space|
      space.define_singleton_method(:repo_wiki?) { false }
      space.define_singleton_method(:all_public?) { all_public }
      space.define_singleton_method(:wiki_entry) { nil }
    end
  end

  test 'a knowledge base: members edit, the creator and developers delete' do
    space = knowledge_base(creator: @member)
    other_member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }

    assert allowed?(other_member, space, :read)
    assert allowed?(other_member, space, :update), 'global wiki update bit'
    assert allowed?(@member, space, :destroy), 'creator, local destroy bit'
    assert_not allowed?(other_member, space, :destroy), 'members have no global destroy bit'
    assert allowed?(@developer, space, :destroy), 'global wiki destroy bit'
  end

  test 'a knowledge base: contractors only read, also what they created' do
    space = knowledge_base(creator: @contractor)

    assert allowed?(@contractor, space, :read)
    assert_not allowed?(@contractor, space, :update)
    assert_not allowed?(@contractor, space, :destroy)
  end

  test 'a knowledge base: non-members read only a public one' do
    outsider = build_user

    assert_not allowed?(outsider, knowledge_base(creator: @member), :read)
    assert allowed?(outsider, knowledge_base(creator: @member, all_public: true), :read)
    assert_not allowed?(outsider, knowledge_base(creator: @member, all_public: true), :update)
  end

  test 'a repo wiki follows the repo' do
    repo = build_repo(team: @team)
    space = WikiSpace.new(id: next_policy_id, team: @team, team_id: @team.id, repo:, repo_id: repo.id,
                          creator_id: @owner.id)
    space.define_singleton_method(:repo_wiki?) { true }
    space.define_singleton_method(:all_public?) { false }
    space.define_singleton_method(:wiki_entry) { nil }

    assert allowed?(@contractor, space, :read)
    assert_not allowed?(@contractor, space, :update)
    assert allowed?(@member, space, :update)
    assert allowed?(@developer, space, :destroy)
    assert_not allowed?(@member, space, :destroy)
    assert_not allowed?(build_user, space, :read)
  end

  test 'a wiki entry is managed through the team wiki bits with its creator as related' do
    entry = WikiEntry.new(id: next_policy_id, team: @team, team_id: @team.id, creator_id: @member.id)
    other_member = build_user.tap { |user| join(user, @team, TeamRole::MEMBER) }

    assert allowed?(@member, entry, :update)
    assert allowed?(@member, entry, :destroy), 'creator'
    assert_not allowed?(other_member, entry, :destroy)
    assert allowed?(@developer, entry, :setting_auth)
    assert_not allowed?(@contractor, entry, :update)
    assert_not allowed?(build_user, entry, :update)
  end
end
