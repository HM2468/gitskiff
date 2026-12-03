# frozen_string_literal: true

require 'test_helper'

# The builtin team roles as seeded: the maintainer row holds the Repo
# Maintainer level (30), the repository role of a custom role is one of the
# six dropdown options (none or a RepoMember level), and the system roles'
# names are reserved against custom roles.
class TeamRoleTest < ActiveSupport::TestCase
  test 'the builtin maintainer role holds the Maintainer repo level' do
    role = TeamRole.system(TeamRole::MAINTAINER)

    assert role.system_default?
    assert_equal 'Maintainer', role.name
    assert_equal RepoMember::MAINTAINER, role.repo_access_level
    assert_equal 'maintainer', role.repo_access_level_key
  end

  # The role form's dropdown: no access (0) or one of the five repository
  # roles; anything else is rejected
  test 'the repository role is none or one of the five levels' do
    assert_equal [ 0, 10, 20, 30, 40, 50 ], TeamRole::REPO_LEVELS
    [ 0, 10, 20, 30, 40, 50 ].each do |level|
      role = TeamRole.new(name: "Level #{level}", team_id: 0, repo_access_level: level)
      role.valid?
      assert_empty role.errors[:repo_access_level], "level #{level}"
    end
    role = TeamRole.new(name: 'Bogus', team_id: 0, repo_access_level: 25)
    assert_not role.valid?
    assert role.errors[:repo_access_level].any?
  end

  test 'the tier keys are the six API values' do
    assert_equal 'none', TeamRole.new(repo_access_level: RepoMember::NO_ACCESS).repo_access_level_key
    assert_equal 'owner', TeamRole.new(repo_access_level: RepoMember::OWNER).repo_access_level_key
  end

  test 'the system roles are listed in ladder order' do
    assert_equal TeamRole::SYSTEM_IDENTS, TeamRole.system_roles.ladder_order.pluck(:ident)
  end

  test 'custom roles may not take a builtin role name' do
    team = IntegrationTests::Fixtures.create_team('itest-role-names')

    [ 'Maintainer', ' maintainer ', '技术负责人' ].each do |name|
      role = team.team_roles.new(name:, ident: TeamRole::DEFAULT_IDENT, system_default: false,
                                 permissions_1: 0, permissions_2: 0)
      assert_not role.valid?, "#{name} is reserved for system roles"
      assert role.errors.of_kind?(:name, :taken_by_system_role), "#{name}: #{role.errors.full_messages.to_sentence}"
    end
  end
end
