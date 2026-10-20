# frozen_string_literal: true

require_relative '../../test_helper'

class RepoTransferImportIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-repo-transfer') }
  shared_fixture(:target_team) { IntegrationTests::Fixtures.create_team('itest-repo-target') }

  setup { sign_in administrator }

  def test_transfer_keeps_old_path_redirect_and_delete_removes_repo
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'transfer-me', user: administrator)
    old_path = repo.path_with_namespace
    target = target_team.namespace

    post "/#{old_path}/settings/transfer", params: {
      confirm_name: old_path, target_namespace: target.complete_path
    }
    assert_response :redirect
    assert_equal target.id, repo.reload.namespace_id
    assert_equal target_team.id, repo.team_id
    get "/#{old_path}"
    assert_response :moved_permanently
    assert_includes response.headers['Location'], repo.path_with_namespace

    current_path = repo.path_with_namespace
    delete "/#{current_path}/settings/danger", params: { confirm_name: current_path }
    assert_response :redirect
    assert_equal root_path, URI(response.location).path, response.body
    assert_not Repo.uncached { Repo.exists?(repo.id) }
  end

  def test_repo_import_forks_a_local_gitaly_repository
    source = IntegrationTests::Fixtures.create_repo(team, path: 'import-source',
                                                    files: { 'itest-source.md' => 'source content' },
                                                    user: administrator)
    # Use the configured internal host so the URL blocker can recognize this
    # as an internal URL and CreateService can fork the local Gitaly repo.
    import_url = source.http_url_to_repo('http://gitskiff.com:3000')
    imported = Repos::CreateService.new(administrator, {
      repo: { name: 'itest-imported', path: 'itest-imported',
              namespace_path: team.path, import_url: }
    }).create

    assert imported.persisted?, "#{imported.errors.full_messages.to_sentence} (URL #{import_url}; forbidden=#{Gitskiff::UrlBlocker.forbidden_fetch_url?(import_url)})"
    assert_equal import_url, imported.import_url
    assert_equal source.repository.commit(source.default_branch).id,
                 imported.repository.commit(imported.default_branch).id
    assert_includes imported.repository.blob_at(imported.repository.commit(imported.default_branch).id,
                                                'itest-source.md').data,
                    'source content'
  end
end
