# frozen_string_literal: true

require_relative '../../../../test_helper'

# CI/CD slice S3 (docs/design/cicd_design.md 6 and 8): the callback endpoint
# POST /api/v1/hooks/cicd/runs/:id, the run state machine, the timeout sweep
# and the delivery log cleanup. Runs are built directly with their callback
# token, so no trigger webhook is sent.
class CicdRunCallbacksIntegrationTest < IntegrationTests::TestCase
  CHECKS = %w[lint test i18n].freeze

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-cicd-callbacks', members: { alice => TeamRole::DEVELOPER })
  end

  shared_fixture(:repo) { IntegrationTests::Fixtures.create_repo(team, path: 'itest-cicd-callbacks', user: alice) }

  shared_fixture(:job) do
    integration = Cicd::Integration.create!(provider: 'webhook', name: "itest #{SecureRandom.hex(3)}", scope_type: 'team',
                                            scope_id: team.id, base_url: 'http://127.0.0.1:9')
    integration.integration_repos.create!(repo:, binding_key: 'ci', trigger_path: '/hook',
                                          config: { 'checks' => CHECKS.map { |key| { 'key' => key } } })
  end

  teardown { restore_singleton_method(Turbo::StreamsChannel, :broadcast_action_later_to) if @broadcasts }

  def test_unknown_runs_wrong_tokens_and_child_runs_all_answer_404
    main = create_trigger
    token = main.callback_token
    child = main.child_runs.first
    [
      callback(main, {}, token: 'gsr_wrong'), callback(main, {}, token: nil), callback(main, {}, token: token.upcase),
      post_callback(child.id, {}, token), post_callback(0, {}, token)
    ].each do |resp|
      assert_equal 404, resp.status
      assert_equal 'not_found', resp.parsed_body.dig('error', 'code')
    end
    assert_equal 'queued', main.reload.status
  end

  def test_callbacks_move_runs_forward_close_unreported_checks_and_revoke_the_token
    # The stub runs with Turbo::StreamsChannel as self: capture a local
    broadcasts = @broadcasts = []
    stub_singleton_method(Turbo::StreamsChannel, :broadcast_action_later_to) do |*streams, action:, targets: nil, **|
      broadcasts << [ streams, action, targets ]
    end
    main = create_trigger
    token = main.callback_token

    resp = callback(main, { status: 'in_progress', external_id: 'gitskiff-ci#18', details_url: 'https://ci.example/job/18/' }, token:)
    assert_equal 200, resp.status
    assert_equal({ 'applied' => true, 'run' => 'applied', 'checks' => {} }, resp.parsed_body)
    main.reload
    assert_equal [ 'in_progress', 'gitskiff-ci#18', 'https://ci.example/job/18/' ], [ main.status, main.external_id, main.details_url ]
    assert main.started_at
    assert main.last_callback_at

    resp = callback(main, { checks: [ { key: 'lint', status: 'completed', conclusion: 'success' },
                                      { key: 'test', status: 'in_progress',
                                        details_url: 'https://ci.example/job/18/pipeline-console/?selected-node=27' } ] }, token:)
    assert_equal({ 'lint' => 'applied', 'test' => 'applied' }, resp.parsed_body['checks'])
    assert_equal 'ignored', resp.parsed_body['run']

    resp = callback(main, { checks: [ { key: 'lint', status: 'in_progress' }, { key: 'lint2', status: 'in_progress' },
                                      { key: 'test', status: 'completed', conclusion: 'failure', summary: '2 failures' } ] }, token:)
    assert_equal({ 'lint' => 'ignored', 'lint2' => 'created', 'test' => 'applied' }, resp.parsed_body['checks'],
                 'a finished check never goes back; an unrequested one is created')
    assert_equal({ 'applied' => false, 'run' => 'ignored', 'checks' => { 'lint' => 'ignored' } },
                 callback(main, { checks: [ { key: 'lint', status: 'completed', conclusion: 'failure' } ] }, token:).parsed_body)

    resp = callback(main, { status: 'completed', conclusion: 'failure' }, token:)
    assert_equal 'applied', resp.parsed_body['run']
    runs = main.reload.child_runs.index_by(&:check_key)
    assert_equal %w[completed failure], [ main.status, main.conclusion ]
    assert_equal %w[success failure], [ runs['ci/lint'].conclusion, runs['ci/test'].conclusion ]
    assert_equal '2 failures', runs['ci/test'].summary
    assert_equal %w[cancelled not_reported], [ runs['ci/i18n'].conclusion, runs['ci/i18n'].reason ]
    assert_equal %w[cancelled not_reported], [ runs['ci/lint2'].conclusion, runs['ci/lint2'].reason ]
    assert_nil main.callback_token_digest
    assert_equal 404, callback(main, { status: 'in_progress' }, token:).status, 'the token stops working with the main run'

    logs = job.integration.integration_events.where(direction: 'in').order(:id).last(5)
    assert_equal %w[processed processed processed ignored processed], logs.map(&:state)
    refute(logs.any? { |log| log.request.to_json.include?(token) })
    run_broadcasts = @broadcasts.select { |streams, _, _| streams == [ [ repo, :checks ] ] }
    assert(run_broadcasts.all? { |_, action, targets| action == :cicd_refresh && targets == '[data-cicd-refresh-src]' })
    @broadcasts = run_broadcasts
    assert_equal 4, @broadcasts.size, 'the callback that changed nothing refreshes nothing'
  end

  def test_a_reporting_check_starts_the_main_run
    main = create_trigger
    callback(main, { checks: [ { key: 'lint', status: 'in_progress' } ] })
    assert_equal 'in_progress', main.reload.status
    assert_equal 'in_progress', main.child_runs.find_by!(check_key: 'ci/lint').status
  end

  def test_invalid_callbacks_change_nothing
    main = create_trigger
    [
      { status: 'running' }, { status: 'completed' }, { conclusion: 'success' }, { status: 'completed', conclusion: 'great' },
      { details_url: 'javascript:alert(1)' }, { details_url: 'https://user:pw@ci.example/' }, { external_id: '' },
      { summary: 42 }, { checks: 'lint' }, { checks: [ { key: 'Lint', status: 'in_progress' } ] },
      { checks: [ { key: 'lint', status: 'in_progress' }, { key: 'lint', status: 'completed', conclusion: 'success' } ] },
      { status: 'in_progress', checks: [ { key: 'lint', status: 'completed' } ] }, [ 'not', 'an', 'object' ], 'not json'
    ].each do |body|
      resp = callback(main, body.is_a?(String) ? body : body.to_json)
      assert_equal 422, resp.status, body.inspect
      assert_equal 'validation_failed', resp.parsed_body.dig('error', 'code')
    end
    main.reload
    assert_equal 'queued', main.status
    assert_equal %w[queued], main.child_runs.pluck(:status).uniq
    assert_equal 14, job.integration.integration_events.where(direction: 'in', state: 'failed')
                         .where("request->>'run_id' = ?", main.id.to_s).count
  end

  def test_oversized_bodies_and_callback_floods_are_refused
    main = create_trigger
    resp = callback(main, { summary: 'x' * Api::V1::Hooks::BaseController::MAX_BODY }.to_json)
    assert_equal 413, resp.status
    assert_equal 'content_too_large', resp.parsed_body.dig('error', 'code')

    Rails.cache.write("cicd:callbacks:#{main.id}:#{Time.current.to_i / 60}", Api::V1::Hooks::CicdRunsController::RATE_LIMIT)
    resp = callback(main, { status: 'in_progress' })
    assert_equal 429, resp.status
    assert_equal 'rate_limited', resp.parsed_body.dig('error', 'code')
    assert_equal 'queued', main.reload.status
  ensure
    Rails.cache.clear
  end

  def test_the_sweep_times_out_silent_runs_and_wraps_up_finished_pipelines
    now = Time.current
    silent = create_trigger(dispatched_at: now - 11.minutes)
    undelivered = create_trigger(dispatched_at: nil, created_at: now - 4.hours)
    fresh = create_trigger(dispatched_at: now - 1.minute)
    running = create_trigger(dispatched_at: now - 2.hours)
    callback(running, { status: 'in_progress' })
    running.update!(started_at: now - 61.minutes)
    passed = create_trigger(checks: %w[lint])
    callback(passed, { checks: [ { key: 'lint', status: 'completed', conclusion: 'success' } ] })
    failed = create_trigger(checks: %w[lint test])
    callback(failed, { checks: [ { key: 'lint', status: 'completed', conclusion: 'success' },
                                 { key: 'test', status: 'completed', conclusion: 'failure' } ] })
    [ passed, failed ].each { |main| main.child_runs.update_all(completed_at: now - 6.minutes) }

    Cicd::TimeoutSweepJob.perform_now(now)

    assert_equal %w[timed_out no_response], [ silent.reload.conclusion, silent.reason ]
    assert_equal %w[timed_out] * CHECKS.size, silent.child_runs.pluck(:conclusion)
    assert_equal %w[timed_out no_response], [ undelivered.reload.conclusion, undelivered.reason ]
    assert_equal 'queued', fresh.reload.status
    assert_equal %w[timed_out timed_out], [ running.reload.conclusion, running.reason ]
    assert_equal %w[success not_reported], [ passed.reload.conclusion, passed.reason ]
    assert_equal 'failure', failed.reload.conclusion
    assert_nil passed.callback_token_digest
  end

  def test_old_delivery_logs_are_cleaned_up
    integration = job.integration
    old = integration.integration_events.create!(direction: 'in', state: 'processed', created_at: 31.days.ago)
    recent = integration.integration_events.create!(direction: 'in', state: 'processed', created_at: 29.days.ago)
    Cicd::IntegrationEventCleanupJob.perform_now
    assert_not Cicd::IntegrationEvent.exists?(old.id)
    assert Cicd::IntegrationEvent.exists?(recent.id)
  end

  private

  def create_trigger(checks: CHECKS, dispatched_at: Time.current, created_at: Time.current)
    identity = { repo:, integration_id: job.integration_id, integration_repo: job, source_key: "cicd_integration:#{job.integration_id}",
                 head_sha: SecureRandom.hex(20), ref: 'refs/heads/main', execution_created_at: created_at, status: 'queued' }
    key = "job:#{job.id}:itest:#{SecureRandom.hex(6)}"
    main = Checks::Run.new(identity.merge(check_key: 'ci', name: 'ci', kind: 'pipeline', idempotency_key: key))
    main.requested_checks = checks
    main.dispatched_at = dispatched_at
    main.assign_callback_token
    main.save!
    checks.each do |check|
      Checks::Run.create!(identity.merge(parent_run: main, check_key: "ci/#{check}", name: check, kind: 'check',
                                         idempotency_key: "#{key}:check:#{check}"))
    end
    main
  end

  def callback(main, body, token: main.callback_token) = post_callback(main.id, body, token)

  def post_callback(id, body, token)
    headers = { 'Content-Type' => 'application/json' }
    headers['Authorization'] = "Bearer #{token}" if token
    post("/api/v1/hooks/cicd/runs/#{id}", params: body.is_a?(String) ? body : body.to_json, headers:)
    response
  end
end
