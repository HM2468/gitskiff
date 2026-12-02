# frozen_string_literal: true

require_relative '../../test_helper'

# Role checks cover the same repo, pull request, ticket, and settings actions
# through the policy layer plus the API / Web request boundaries. This team
# is private to the class so other lanes cannot change its memberships.
class TeamRoleMatrixIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:manager) { IntegrationTests::Fixtures.create_user('itest-role-manager') }
  shared_fixture(:maintainer) { IntegrationTests::Fixtures.create_user('itest-role-maintainer') }
  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team(
      'itest-role-matrix',
      members: { manager => TeamRole::MANAGER, maintainer => TeamRole::MAINTAINER,
                 alice => TeamRole::DEVELOPER, bob => TeamRole::MEMBER, carol => TeamRole::CONTRACTOR }
    )
  end
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'role-matrix', user: administrator)
  end
  shared_fixture(:pull) { IntegrationTests::Fixtures.pull_request(repo, user: alice) }

  def role_users
    {
      TeamRole::OWNER => administrator,
      TeamRole::MANAGER => manager,
      TeamRole::MAINTAINER => maintainer,
      TeamRole::DEVELOPER => alice,
      TeamRole::MEMBER => bob,
      TeamRole::CONTRACTOR => carol
    }
  end

  def test_builtin_role_matrix_for_repo_pull_request_ticket_and_settings
    expected = {
      TeamRole::OWNER => [ true, true, true, true, true ],
      TeamRole::MANAGER => [ true, true, true, true, true ],
      TeamRole::MAINTAINER => [ true, true, true, true, false ],
      TeamRole::DEVELOPER => [ true, true, true, true, false ],
      TeamRole::MEMBER => [ true, false, false, true, false ],
      # No repo bit: a contractor is no repository member — the private repo
      # is hidden, its API answers 403 / 404
      TeamRole::CONTRACTOR => [ false, false, false, false, false ]
    }

    role_users.each do |ident, user|
      repo_read, repo_write, merge_pr, create_ticket, settings = expected.fetch(ident)
      assert_equal repo_read, user.can?(:read, repo), "#{ident}: private repo read"
      assert_equal repo_write, user.can?(:push_code, repo), "#{ident}: repo write"
      assert_equal merge_pr, user.can?(:accept_pr, pull), "#{ident}: PR merge"
      assert_equal create_ticket, user.can?(:create_ticket, team), "#{ident}: ticket write"
      assert_equal settings, team.manageable_by?(user), "#{ident}: settings access"

      response = api_get(repo_url(repo.path_with_namespace), token: token_for(user))
      if repo_read
        assert_status 200, response
      else
        assert_includes [ 403, 404 ], response.status, "#{ident}: the private repo is not returned"
      end
    end
  end

  # The contractor is no repository member: the team's tickets stay readable
  # — a ticket is the team's, bound to the repository or not — while the
  # private repository, its wiki and its pull requests do not; an explicit
  # repo_members grant is what gives repository access
  def test_a_contractor_is_no_repository_member
    assert_equal 0, carol.repo_access_level(repo)
    assert_not_includes TeamPolicy::Scope.new(carol, team.reload).resolve_repos.ids, repo.id
    assert RepoPolicy.new(carol, repo).read_ticket?
    assert_not RepoPolicy.new(carol, repo).read_wiki?
    assert_not PullRequestPolicy.new(carol, pull).read?

    ticket = IntegrationTests::Fixtures.ticket(team:, user: alice, title: 'itest contractor ticket', repo_id: repo.id)
    assert TicketPolicy.new(carol, ticket).read?, 'a team ticket bound to the private repo'

    public_repo = IntegrationTests::Fixtures.create_repo(team, path: "itest-role-public-#{SecureRandom.hex(3)}",
                                                          user: administrator, visibility: 'public')
    assert carol.can?(:read, public_repo), "a public team repo reads like anyone's"
  end

  # What sets the maintainer apart from the developer: editing / closing
  # someone else's pull request (level 30), while every settings page stays
  # closed (40)
  def test_maintainer_edits_others_pull_requests_but_gets_no_settings
    maintainer_user = maintainer
    assert_equal RepoMember::MAINTAINER, maintainer_user.repo_access_level(repo)

    [ maintainer_user, manager, administrator ].each do |user|
      assert user.can?(:update_pull_request, repo), "#{user.username}: edit others' pull request"
      assert user.can?(:close_pull_request, repo), "#{user.username}: close others' pull request"
    end
    [ alice, bob, carol ].each do |user|
      assert_not user.can?(:update_pull_request, repo), "#{user.username}: edit others' pull request"
      assert_not user.can?(:close_pull_request, repo), "#{user.username}: close others' pull request"
    end

    assert maintainer_user.can?(:release_update, repo), 'releases stay with Developer (setting_repo! gate)'
    assert_not maintainer_user.can?(:setting, repo), 'repo settings stay with Admin'
    assert_not maintainer_user.can?(:webhook, repo)
    assert_not maintainer_user.can?(:deploy_key, repo)
    assert_not maintainer_user.can?(:lfs, repo)
  end

  def test_ticket_write_permission_matches_role_matrix
    issue_type = team.ticket_types.find_by!(type_name: 'issue')
    allowed = [ TeamRole::OWNER, TeamRole::MANAGER, TeamRole::MAINTAINER, TeamRole::DEVELOPER, TeamRole::MEMBER ]

    role_users.each do |ident, user|
      response = api_post("/teams/#{team.path}/tickets",
                          { title: "itest #{ident} #{SecureRandom.hex(3)}", ticket_type_id: issue_type.id },
                          token: token_for(user))
      if allowed.include?(ident)
        assert_status 201, response
        assert_equal user.username, response.json.dig('author', 'username')
      else
        assert_error response, 403, 'forbidden'
      end
    end
  end

  def test_team_settings_page_follows_settings_permission
    role_users.each do |ident, user|
      sign_in user
      get "/#{team.path}/settings"
      if [ TeamRole::OWNER, TeamRole::MANAGER ].include?(ident)
        assert_response :success, "#{ident} should manage team settings"
      else
        assert_response :forbidden, "#{ident} should not manage team settings"
      end
      sign_out user
    end
  end
end
