# frozen_string_literal: true

require_relative '../../test_helper'

class RepoTransferIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-repo-transfer') }
  shared_fixture(:target_team) { IntegrationTests::Fixtures.create_team('itest-repo-target') }

  setup { sign_in administrator }

  # A transfer is a new address, not a rename (docs/design/path_history.md): nothing
  # is recorded, the old address no longer resolves and its page is not
  # found; deleting removes the repository
  def test_transfer_drops_the_old_address_and_delete_removes_repo
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'transfer-me', user: administrator)
    old_path = repo.path_with_namespace
    target = target_team.namespace

    post "/#{old_path}/settings/transfer", params: {
      confirm_name: old_path, target_namespace: target.complete_path
    }
    assert_response :redirect
    assert_equal target.id, repo.reload.namespace_id
    assert_equal target_team.id, repo.team_id
    assert_nil Repo.find_with_namespace(old_path), 'the old address is gone'
    assert_empty RepoPathHistory.where(repo_id: repo.id)

    # No route takes an address that is no repository's (the route constraints
    # match current paths only), which the test environment raises instead of
    # answering 404
    begin
      get "/#{old_path}"
      assert_response :not_found, 'the old address is not redirected to the new one'
    rescue ActionController::RoutingError
      nil
    end

    current_path = repo.path_with_namespace
    delete "/#{current_path}/settings/danger", params: { confirm_name: current_path }
    assert_response :redirect
    assert_equal team_home_repos_path(namespace: target.path), URI(response.location).path, response.body
    assert_not Repo.uncached { Repo.exists?(repo.id) }
  end

  # Repository members are grants of the namespace a repository leaves: a
  # transfer drops every record. In a team everyone then acts by their team
  # role; a personal repository is owned through its new owner's record
  def test_transfer_resets_the_repository_members
    team_a = IntegrationTests::Fixtures.create_team('itest-transfer-a')
    team_b = IntegrationTests::Fixtures.create_team('itest-transfer-b')
    outsider = IntegrationTests::Fixtures.create_user('itest-transfer-outsider')
    service = Repos::Transfer::TransferService.new

    # personal -> team: the old owner keeps no Owner record
    repo = IntegrationTests::Fixtures.create_repo(bob, path: 'itest-transfer-members', user: bob)
    repo.repo_members.create!(user: outsider, access_level: :developer, invited_by: bob)
    service.transfer(repo, team_a, administrator.id)
    assert_empty repo.reload.repo_members
    refute RepoPolicy.new(bob, repo).destroy?, 'the former owner cannot delete it any more'
    assert_equal 0, outsider.repo_access_level(repo)

    # team -> team: grants made in team A do not follow it into team B
    repo.repo_members.create!(user: outsider, access_level: :owner, invited_by: administrator)
    service.transfer(repo, team_b, administrator.id)
    assert_empty repo.reload.repo_members
    refute RepoPolicy.new(User.find(outsider.id), repo).destroy?

    # team -> personal: only the new owner's Owner record
    repo.repo_members.create!(user: outsider, access_level: :developer, invited_by: administrator)
    service.transfer(repo, carol, administrator.id)
    repo.reload
    assert_equal [ [ carol.id, 'owner' ] ], repo.repo_members.pluck(:user_id, :access_level)
    assert RepoPolicy.new(carol, repo).destroy?
  end

  # --- remote URL import --------------------------------------------------------
end
