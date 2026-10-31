# frozen_string_literal: true

require 'test_helper'

class CicdModelsTest < ActiveSupport::TestCase
  self.use_transactional_tests = true

  setup do
    setup_release_test_context
    team = Team.create!(name: "CI team #{SecureRandom.hex(4)}", path: "ci-team-#{SecureRandom.hex(4)}", owner: @user)
    namespace = Namespace.create!(kind: 'team', entity_id: team.id, owner: @user,
      name: team.name, complete_name: team.name, path: team.path, complete_path: team.complete_path)
    @repo.update!(team_id: team.id, namespace:)
    @integration = Cicd::Integration.create!(provider: 'jenkins', name: 'Build server', scope_type: 'team', scope_id: team.id)
    @job = create_job('enabled')
  end
  teardown do
    # The enclosing test transaction removes records; restore only the callbacks.
    Repo.set_callback(:commit, :after, :on_repo_commit)
    Release.set_callback(:commit, :after, :expire_latest_release_key)
  end

  test 'one integration supports several jobs for the same repository, sharing a trigger path' do
    build = create_job('build', trigger_path: '/generic-webhook-trigger/invoke?token=shared')
    deploy = create_job('deploy', trigger_path: build.trigger_path)

    assert_not_equal build.id, deploy.id
    duplicate = @integration.integration_repos.build(repo: @repo, binding_key: 'another', trigger_path: 'folder/build',
                                                     config: { 'checks' => [ { 'key' => 'unit' } ] })
    assert_not duplicate.valid?
    assert duplicate.errors[:external_project_id].present?
  end

  test 'the database keeps enabled job names unique per repository' do
    other = Cicd::Integration.create!(provider: 'webhook', name: 'Other server', scope_type: 'team', scope_id: @integration.scope_id)
    row = { integration_id: other.id, repo_id: @repo.id, binding_key: @job.binding_key, enabled: true, config: {},
            created_at: Time.current, updated_at: Time.current }
    assert_raises(ActiveRecord::RecordNotUnique) { in_savepoint { Cicd::IntegrationRepo.insert_all!([ row ]) } }
    assert Cicd::IntegrationRepo.insert_all!([ row.merge(enabled: false) ])
  end

  test 'only integration-sourced main runs and checks exist, and only main runs hold a token digest' do
    run = build_run(kind: 'pipeline', check_key: 'enabled')
    run.assign_callback_token
    run.save!
    assert_equal run.callback_token_digest, Checks::Run.find(run.id).callback_token_digest
    assert_raises(ActiveRecord::StatementInvalid) { in_savepoint { Checks::Run.where(id: run.id).update_all(kind: 'status') } }
    check = build_run
    check.save!
    assert_raises(ActiveRecord::StatementInvalid) { in_savepoint { check.update_columns(callback_token_digest: 'a' * 64) } }
    assert_raises(ActiveRecord::StatementInvalid) { in_savepoint { Checks::Run.where(id: check.id).update_all(source_key: "reporter:#{@user.id}") } }
  end

  test 'a run requires an idempotent identity and compatible execution state' do
    run = build_run(idempotency_key: nil)
    assert_not run.valid?
    assert run.errors[:external_id].present?
    run.idempotency_key = SecureRandom.uuid
    run.status = 'completed'
    assert_not run.valid?
    run.conclusion = 'success'
    run.completed_at = Time.current
    assert run.valid?, run.errors.full_messages.inspect
  end

  test 'a completed run cannot regress to an old running callback' do
    run = build_run(status: 'completed', conclusion: 'success', completed_at: Time.current)
    run.save!
    run.status = 'in_progress'
    run.conclusion = nil
    assert_not run.valid?
    assert run.errors[:status].present?
  end

  private

  # A failed statement aborts the whole test transaction in PostgreSQL
  def in_savepoint(&) = ActiveRecord::Base.transaction(requires_new: true, &)

  def create_job(key, **attributes)
    @integration.integration_repos.create!({ repo: @repo, binding_key: key, trigger_path: "/job/#{key}",
                                             config: { 'checks' => [ { 'key' => 'tests' } ] } }.merge(attributes))
  end

  def build_run(**attributes)
    Checks::Run.new({ repo: @repo, integration: @integration, integration_repo: @job,
                     source_key: "cicd_integration:#{@integration.id}", check_key: 'enabled/tests', name: 'Tests',
                     kind: 'check', head_sha: 'a' * 40, idempotency_key: SecureRandom.uuid,
                     execution_created_at: Time.current, status: 'queued' }.merge(attributes))
  end
end
