# frozen_string_literal: true

require_relative '../../test_helper'

class RepoSettingsIntegrationTest < IntegrationTests::TestCase
  shared_fixture(:team) { IntegrationTests::Fixtures.create_team('itest-repo-settings') }
  shared_fixture(:repo) do
    IntegrationTests::Fixtures.create_repo(team, path: 'itest-settings', user: administrator)
  end

  setup { sign_in administrator }

  def settings_path(action)
    "/#{repo.path_with_namespace}/settings/#{action}"
  end

  def test_basic_visibility_features_and_archive_settings
    patch settings_path('basic'), params: { repo: { name: 'itest settings renamed', description: 'updated in integration test' } }
    assert_response :redirect
    assert_equal [ 'itest settings renamed', 'updated in integration test' ],
                 [ repo.reload.name, repo.description ]

    patch settings_path('visibility'), params: { repo: { visibility: 'public' } }
    assert_response :redirect
    assert repo.reload.visibility_public?

    patch settings_path('features'), params: { repo: { pr_enabled: '0', wiki_enabled: '0', squash_enabled: '1' } },
                                      as: :json
    assert_response :success
    assert_equal({ 'ok' => true }, response.parsed_body)
    repo.reload
    assert_equal [ false, false, true ], [ repo.pr_enabled?, repo.wiki_enabled?, repo.squash_enabled? ]

    patch settings_path('archive'), params: { repo: { archived: '1' } }
    assert_response :redirect
    assert repo.reload.archived?

    result = Repos::Files::CommitService.new(
      administrator, repo, [ { method: 'add', path: 'itest-archived.md', content: 'write denied' } ],
      { branch: repo.default_branch, message: 'itest: archived write' }
    ).call
    assert_equal :error, result[:status]

    patch settings_path('archive'), params: { repo: { archived: '0' } }
    assert_response :redirect
    refute repo.reload.archived?
  end

  def test_branch_batch_protection_and_deleted_branch_restore
    protected_branch = "itest-protected-#{SecureRandom.hex(4)}"
    deleted_branch = "itest-restored-#{SecureRandom.hex(4)}"
    [ protected_branch, deleted_branch ].each do |name|
      created = Repos::Branches::CreateService.new(
        repo, administrator, branch_name: name, ref: repo.default_branch
      ).call
      assert created.success?, created.message
    end

    batch = Repos::Branches::BatchProtectService.new(
      repo, administrator, [ protected_branch ], { 'type' => 'protected' }
    )
    batch.run_worker
    assert_equal 'done', batch.progress[:status]
    assert_equal 1, batch.progress[:success_count]
    assert_equal 'protected', repo.effective_branch_protection_state(protected_branch)

    sha = repo.repository.find_branch(deleted_branch).commit.id
    deleted = Repos::Branches::DeleteService.new(repo, administrator, branch_name: deleted_branch).call
    assert deleted.success?, deleted.message
    assert repo.branches.only_deleted.exists?(name: deleted_branch)

    restored = Repos::Branches::RestoreService.new(repo, administrator,
                                                    branch_name: deleted_branch, ref: sha).call
    assert restored.success?, restored.message
    assert repo.repository.branch_exists?(deleted_branch)
    assert repo.branches.without_deleted.exists?(name: deleted_branch)
  end
end
