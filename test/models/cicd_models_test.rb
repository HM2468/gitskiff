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
    @integration.integration_repos.create!(repo: @repo, binding_key: 'enabled')
  end
  teardown do
    # The enclosing test transaction removes records; restore only the callbacks.
    Repo.set_callback(:commit, :after, :on_repo_commit)
    Release.set_callback(:commit, :after, :expire_latest_release_key)
  end

  test 'one integration supports several jobs for the same repository' do
    integration = @integration
    build = integration.integration_repos.create!(repo: @repo, binding_key: 'build', external_project_id: 'folder/build')
    deploy = integration.integration_repos.create!(repo: @repo, binding_key: 'deploy', external_project_id: 'folder/deploy')

    assert_not_equal build.id, deploy.id
    duplicate = integration.integration_repos.build(repo: @repo, binding_key: 'another', external_project_id: build.external_project_id)
    assert_not duplicate.valid?
    assert duplicate.errors[:external_project_id].present?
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

  def build_run(**attributes)
    Checks::Run.new({ repo: @repo, source_key: "reporter:#{@user.id}", check_key: 'backend/tests', name: 'Tests',
                     kind: 'check', head_sha: 'a' * 40, idempotency_key: SecureRandom.uuid,
                     execution_created_at: Time.current, status: 'queued' }.merge(attributes))
  end
end
