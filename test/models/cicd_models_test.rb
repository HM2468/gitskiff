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
    assert_equal 64, integration.inbound_token.length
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

  test 'external attempt identity is isolated by source and attempt' do
    first = build_run(external_id: 'project:1/pipeline:42', attempt: 1)
    first.save!
    duplicate = build_run(external_id: first.external_id, attempt: 1)
    assert_not duplicate.valid?
    assert duplicate.errors[:external_id].present?
    retry_run = build_run(external_id: first.external_id, attempt: 2)
    assert retry_run.valid?, retry_run.errors.full_messages.inspect
  end

  test 'a completed run cannot regress to an old running callback' do
    run = build_run(status: 'completed', conclusion: 'success', completed_at: Time.current)
    run.save!
    run.status = 'in_progress'
    run.conclusion = nil
    assert_not run.valid?
    assert run.errors[:status].present?
  end

  test 'mandatory reports must be imported before results become ready' do
    run = build_run(detail: { expected_reports: [ 'sarif/security' ] })
    run.save!
    report = run.reports.create!(report_key: 'sarif/security', format: 'sarif', content_digest: 'b' * 64)
    run.reports_state = 'ready'
    assert_not run.valid?
    report.update!(state: 'ready', imported_at: Time.current)
    assert run.valid?, run.errors.full_messages.inspect
  end

  test 'same-run report ownership is enforced even when model validation is bypassed' do
    run = build_run(detail: { expected_reports: [ 'sarif/security' ] })
    run.save!
    report = run.reports.create!(report_key: 'sarif/security', format: 'sarif', content_digest: 'b' * 64)
    other = build_run
    other.save!
    finding = Checks::Finding.new(run: other, report:, finding_key: 'finding-1', tool_key: 'scanner', level: 'failure')
    assert_not finding.valid?
    assert finding.errors[:report].present?

    assert_raises ActiveRecord::InvalidForeignKey do
      Checks::Finding.transaction(requires_new: true) do
        Checks::Finding.insert_all!([ {
          run_id: other.id, report_id: report.id, finding_key: 'finding-1', tool_key: 'scanner',
          level: 'failure', created_at: Time.current, updated_at: Time.current
        } ])
      end
    end
  end

  test 'published reports reject late additions to their findings' do
    run = build_run(detail: { expected_reports: [ 'sarif/security' ] })
    run.save!
    report = run.reports.create!(report_key: 'sarif/security', format: 'sarif', content_digest: 'b' * 64,
                                 state: 'ready', imported_at: Time.current)
    finding = Checks::Finding.new(run:, report:, finding_key: 'late', tool_key: 'scanner', level: 'failure')
    assert_not finding.valid?
    assert finding.errors[:report].present?
  end

  test 'same-run step parent ownership is enforced by a composite foreign key' do
    first = build_run
    first.save!
    second = build_run
    second.save!
    parent = first.steps.create!(status: 'queued', detail: { kind: 'job', name: 'Tests' })

    assert_raises ActiveRecord::InvalidForeignKey do
      Checks::Step.transaction(requires_new: true) do
        Checks::Step.insert_all!([ {
          run_id: second.id, parent_id: parent.id, status: 'queued', detail: { kind: 'step', name: 'Wrong run' },
          created_at: Time.current, updated_at: Time.current
        } ])
      end
    end
  end

  test 'finding dismissals are scoped by source and retain immutable reasons' do
    dismissal = Checks::FindingDismissal.create!(repo: @repo, user: @user, source_key: "reporter:#{@user.id}",
                                                 tool_key: 'scanner', fingerprint: 'shared-fingerprint',
                                                 detail: { reason: 'false_positive' })
    different = Checks::FindingDismissal.new(repo: @repo, user: @user, source_key: 'reporter:999',
                                             tool_key: 'scanner', fingerprint: dismissal.fingerprint,
                                             detail: { reason: 'accepted_risk' })
    assert different.valid?, different.errors.full_messages.inspect
    dismissal.reason = 'wont_fix'
    assert_not dismissal.valid?
    dismissal.reload
    dismissal.update!(revoked_at: Time.current, revocation_reason: 'Reviewed again')
    assert_not Checks::FindingDismissal.effective.exists?(dismissal.id)
  end

  test 'manual gate passes require an expiry and an exact context match' do
    override = PrGateOverride.new(head_sha: 'a' * 40, action: 'mark_passed', context_digest: 'b' * 64,
                                   detail: { reason: 'Approved exception', gate_snapshot: {} })
    override.validate
    assert override.errors[:expires_at].present?
    override.expires_at = 1.hour.from_now
    assert override.effective_for?(head_sha: 'a' * 40, context_digest: 'b' * 64)
    assert_not override.effective_for?(head_sha: 'a' * 40, context_digest: 'c' * 64)
    assert_not override.effective_for?(head_sha: 'a' * 40, context_digest: 'b' * 64, at: 2.hours.from_now)
  end

  test 'deploying the same SHA twice creates distinct records and preserves the current environment' do
    environment = DeploymentEnvironment.create!(repo: @repo, name: 'production')
    first = create_deployment(environment)
    environment.update!(current_deployment: first)
    second = create_deployment(environment, previous_deployment: first)
    assert_not_equal first.id, second.id
    assert_equal first.id, environment.reload.current_deployment_id
    environment.update!(current_deployment: second)
    assert_equal second.id, environment.reload.current_deployment_id
  end

  test 'environment current pointers cannot reference another environment' do
    production = DeploymentEnvironment.create!(repo: @repo, name: 'production')
    staging = DeploymentEnvironment.create!(repo: @repo, name: 'staging')
    deployment = create_deployment(staging)
    production.current_deployment = deployment
    assert_not production.valid?
    assert_raises ActiveRecord::InvalidForeignKey do
      DeploymentEnvironment.transaction(requires_new: true) do
        DeploymentEnvironment.where(id: production.id).update_all(current_deployment_id: deployment.id)
      end
    end
  end

  test 'report cleanup preserves deployment history and nullifies only its run link' do
    run = build_run
    run.save!
    environment = DeploymentEnvironment.create!(repo: @repo, name: 'production')
    deployment = create_deployment(environment, run:)
    run.delete
    deployment.reload
    assert_nil deployment.run_id
    assert_equal @repo.id, deployment.repo_id
  end

  private

  def build_run(**attributes)
    Checks::Run.new({ repo: @repo, source_key: "reporter:#{@user.id}", check_key: 'backend/tests', name: 'Tests',
                     kind: 'check', head_sha: 'a' * 40, idempotency_key: SecureRandom.uuid,
                     execution_created_at: Time.current, status: 'queued' }.merge(attributes))
  end

  def create_deployment(environment, **attributes)
    Deployment.create!({ repo: @repo, environment:, source_key: "reporter:#{@user.id}",
                         sha: 'a' * 40, idempotency_key: SecureRandom.uuid, status: 'success',
                         deployed_at: Time.current, finished_at: Time.current }.merge(attributes))
  end
end
