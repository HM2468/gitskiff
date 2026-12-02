# frozen_string_literal: true

require 'test_helper'

# The builtin team roles as seeded: the maintainer row derives the Maintainer
# repo level (30), the system roles list in ladder order, and their names are
# reserved against custom roles.
class TeamRoleTest < ActiveSupport::TestCase
  test 'the builtin maintainer role derives the Maintainer repo level' do
    role = TeamRole.system(TeamRole::MAINTAINER)

    assert role.system_default?
    assert_equal 'Maintainer', role.to_text
    assert role.global_maintain_repo?
    assert role.push_repo?, 'pushing needs the local push bit (TeamPolicy#push_repo!)'
    assert role.setting_repo?, 'release management goes through the setting_repo! gate'
    assert_not role.global_setting_repo?
    assert_equal RepoMember::MAINTAINER, role.repo_access_level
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
