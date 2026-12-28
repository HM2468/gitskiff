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

    patch settings_path('features'), params: { repo: { squash_enabled: '0', forbid_force_push: '1' } },
                                      as: :json
    assert_response :success
    assert_equal({ 'ok' => true }, response.parsed_body)
    repo.reload
    assert_equal [ false, true ], [ repo.squash_enabled?, repo.forbid_force_push? ]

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

  # The enqueuing callers, which the workers' own tests skip: the batch one
  # rescues everything, so a wrong job name would only show as a failed batch
  def test_branch_jobs_are_enqueued
    batch = Repos::Branches::BatchProtectService.new(repo, administrator, [ repo.default_branch ], { 'type' => 'protected' })
    protects = capture_enqueues(Repos::Branches::BatchProtectJob)
    batch.enqueue_worker
    assert_equal [ repo.id ], protects.map(&:first)

    list = Repos::Branches::ListService.new(repo, administrator)
    list.define_singleton_method(:counts_diverge?) { true }
    list.define_singleton_method(:sql_branch_count) { 1 }
    list.define_singleton_method(:git_branch_count) { 2 }
    syncs = capture_enqueues(Repos::Branches::SyncJob)
    list.send(:trigger_sync_if_needed)
    assert_equal [ [ repo.id ] ], syncs
  ensure
    batch&.send(:write_cache, status: Repos::Branches::BatchProtectService::STATUS_DONE)
    restore_singleton_method(Repos::Branches::BatchProtectJob, :perform_later)
    restore_singleton_method(Repos::Branches::SyncJob, :perform_later)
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
