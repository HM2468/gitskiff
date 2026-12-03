# frozen_string_literal: true

require 'test_helper'
require_relative 'policy_test_helper'

# TeamPolicy: team-level actions of the builtin roles, how local ("related to
# me") bits, global bits and the team-admin switch combine, and the two
# repository gates a team has: creating repositories and public ones.
class TeamPolicyTest < ActiveSupport::TestCase
  include PolicyTestHelper

  ACTIONS = %i[
    member create_repo open_source
    read_ticket create_ticket update_ticket update_ticket_main destroy_ticket
    read_wiki create_wiki update_wiki destroy_wiki setting_wiki
    read_sprint create_sprint update_sprint destroy_sprint
    read_member add_member_member destroy_member setting_member change_role_member
    admin_team general_team_setting role_team_setting cicd_team_setting webhook_team_setting
    remove_team global_admin_team
  ].freeze

  MANAGEMENT = %i[
    add_member_member destroy_member setting_member admin_team general_team_setting role_team_setting
    cicd_team_setting webhook_team_setting global_admin_team
  ].freeze

  # Without a block, a local bit alone answers false where the action is
  # about someone else's data (update / destroy tickets). Creating a
  # repository needs Repo Developer, a public one Repo Admin.
  EXPECTED = {
    TeamRole::OWNER => ACTIONS,
    TeamRole::MANAGER => ACTIONS - %i[change_role_member remove_team],
    TeamRole::MAINTAINER => %i[
      member create_repo read_ticket create_ticket update_ticket update_ticket_main
      read_wiki create_wiki update_wiki destroy_wiki setting_wiki
      read_sprint create_sprint update_sprint destroy_sprint read_member
    ],
    TeamRole::DEVELOPER => %i[
      member create_repo read_ticket create_ticket update_ticket update_ticket_main
      read_wiki create_wiki update_wiki destroy_wiki setting_wiki
      read_sprint create_sprint update_sprint destroy_sprint read_member
    ],
    TeamRole::MEMBER => %i[
      member read_ticket create_ticket read_wiki create_wiki update_wiki setting_wiki
      read_sprint create_sprint read_member
    ],
    # No repository role: a contractor is no repository member
    TeamRole::CONTRACTOR => %i[member read_ticket read_wiki read_sprint]
  }.freeze

  setup do
    @owner = build_user
    @team = build_team(owner: @owner)
    join(@owner, @team, TeamRole::OWNER)
  end

  test 'builtin role matrix' do
    EXPECTED.each do |ident, expected|
      user = ident == TeamRole::OWNER ? @owner : build_user.tap { |u| join(u, @team, ident) }

      assert_equal expected.sort, allowed_actions(user, @team, ACTIONS).sort, "#{ident} team actions"
    end
  end

  test 'a non-member has no team access' do
    assert_empty allowed_actions(build_user, @team, ACTIONS)
  end

  # The repository gates read the role's repository level alone: Developer
  # and above create repositories, Admin and above public ones
  test 'creating repositories follows the repository role of the role' do
    { 0 => [], RepoMember::READER => [], RepoMember::DEVELOPER => %i[create_repo],
      RepoMember::MAINTAINER => %i[create_repo], RepoMember::ADMIN => %i[create_repo open_source],
      RepoMember::OWNER => %i[create_repo open_source] }.each do |level, expected|
      user = build_user
      join(user, @team, custom_role({}, repo_access_level: level))

      assert_equal expected, allowed_actions(user, @team, %i[create_repo open_source]), "level #{level}"
    end
  end

  test 'only the owner may change roles or remove the team' do
    manager = build_user
    join(manager, @team, TeamRole::MANAGER)

    assert allowed?(@owner, @team, :change_role_member)
    assert allowed?(@owner, @team, :remove_team)
    assert_not allowed?(manager, @team, :change_role_member)
    assert_not allowed?(manager, @team, :remove_team)
  end

  # Local bits answer through the caller's block ("related to me"), global
  # bits answer for all team data without it
  test 'a local bit defers to the block, a global bit does not' do
    developer = build_user
    join(developer, @team, TeamRole::DEVELOPER)
    manager = build_user
    join(manager, @team, TeamRole::MANAGER)

    assert TeamPolicy.new(developer, @team).destroy_ticket! { true }, 'local destroy bit, related to me'
    assert_not TeamPolicy.new(developer, @team).destroy_ticket! { false }, 'local destroy bit, not related'
    assert TeamPolicy.new(manager, @team).destroy_ticket! { false }, 'global destroy bit'
  end

  test 'a role without a resource bit is denied even when the block allows' do
    contractor = build_user
    join(contractor, @team, TeamRole::CONTRACTOR)

    assert_not TeamPolicy.new(contractor, @team).destroy_ticket! { true }
    assert_not TeamPolicy.new(contractor, @team).create_wiki! { true }
  end

  test 'team management bits need the team admin switch' do
    _col, offset = TeamRoleRule.column_and_offset_for(:team_setting)
    general_bit = TeamRoleRule::RULES[:admin_function][:resources][:team_setting][:rules][:general][:value]
    without_switch = TeamRole.new(id: next_policy_id, name: 'no switch', permissions_2: general_bit << offset)
    with_switch = custom_role({ 'admin' => { 'team_setting' => %w[general] } })
    user_without = build_user
    join(user_without, @team, without_switch)
    user_with = build_user
    join(user_with, @team, with_switch)

    assert_not allowed?(user_without, @team, :general_team_setting)
    assert allowed?(user_with, @team, :general_team_setting)
    assert_not allowed?(user_with, @team, :role_team_setting), 'only the granted scope'
  end

  test 'a custom role grants exactly its checked actions' do
    role = custom_role({ 'general' => { 'ticket' => %w[read create] }, 'global' => { 'ticket' => %w[read] } })
    user = build_user
    join(user, @team, role)

    assert_equal %i[member read_ticket create_ticket], allowed_actions(user, @team, ACTIONS)
    assert_empty MANAGEMENT & allowed_actions(user, @team, MANAGEMENT)
  end
end
