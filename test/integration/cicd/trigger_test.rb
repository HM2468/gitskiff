# frozen_string_literal: true

require_relative '../../test_helper'
require 'socket'

# CI/CD slice S2 (docs/design/cicd_design.md 7): published events create a main run
# plus child check runs for every matching job and deliver a signed trigger
# webhook to a process-local receiver. The private-network allowlist is
# stubbed to this loopback receiver only; the blocked case runs without it.
class CicdTriggerIntegrationTest < IntegrationTests::TestCase
  SIGNING_SECRET = 'itest-cicd-signing'

  shared_fixture(:team) do
    IntegrationTests::Fixtures.create_team('itest-cicd', members: { alice => TeamRole::DEVELOPER })
  end

  # Answers each request with the next status (the last one repeats) and
  # records what it received
  class Receiver
    attr_reader :requests, :url

    def initialize(statuses = [ 200 ])
      @server = TCPServer.new('127.0.0.1', 0)
      @url = "http://127.0.0.1:#{@server.addr[1]}"
      @statuses = statuses
      @requests = Queue.new
      @thread = Thread.new { loop { serve(@server.accept) } }
    end

    def take(count = 1) = Array.new(count) { Timeout.timeout(10) { @requests.pop } }

    def close
      @thread.kill
      @server.close
    end

    private

    def serve(client)
      request_line = client.gets.to_s
      headers = {}
      while (line = client.gets) && line != "\r\n"
        name, value = line.split(':', 2)
        headers[name] = value.to_s.strip
      end
      body = client.read(headers.fetch('Content-Length').to_i)
      status = @statuses.size > 1 ? @statuses.shift : @statuses.first
      client.write("HTTP/1.1 #{status} X\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
      @requests << { request_line:, headers:, body:, payload: JSON.parse(body) }
    ensure
      client&.close
    end
  end

  teardown do
    # Only when stubbed: without a snapshot the helper removes the method
    restore_singleton_method(Cicd::AllowedHosts, :current) if @allowlist_stubbed
    @receiver&.close
  end

  def test_a_new_pull_request_triggers_its_job_with_a_signed_payload_once
    repo, integration = setup_job
    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd pull request', user: alice)

    request = @receiver.take.first
    main = Checks::Run.pipelines.find_by!(repo_id: repo.id, pull_request_id: pull.id)
    assert_equal %w[ci/lint ci/test], main.child_runs.order(:id).pluck(:check_key)
    assert_equal %w[queued queued], main.child_runs.pluck(:status)
    assert_equal [ 1, 1 ], main.child_runs.pluck(:attempt)

    assert_match %r{\APOST /hook\?token=itest HTTP/}, request[:request_line]
    assert_equal 'check_run.requested', request[:headers]['X-Gitskiff-Event']
    assert_equal "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', SIGNING_SECRET, request[:body])}",
                 request[:headers]['X-Gitskiff-Signature']
    payload = request[:payload]
    assert_equal request[:headers]['X-Gitskiff-Delivery'], payload['delivery_id']
    assert_nil request[:headers]['Authorization']
    assert_equal({ 'id' => main.id, 'job' => 'ci', 'attempt' => 1, 'checks' => %w[lint test], 'timeout_minutes' => 60 },
                 payload['run'].except('callback_url', 'callback_token'))
    assert payload['run']['callback_url'].end_with?("/api/v1/hooks/cicd/runs/#{main.id}")
    assert main.reload.callback_token_matches?(payload['run']['callback_token'])
    assert_equal pull.head_sha, payload['head_sha']
    assert_equal({ 'kind' => 'pull_request', 'reason' => 'created' }, payload['trigger'].except('sender'))
    assert_equal pull.iid, payload.dig('pull_request', 'iid')
    assert_equal repo.http_url_to_repo, payload.dig('repo', 'clone_url')

    assert main.dispatched_at
    assert_equal 200, main.dispatch['status']
    log = integration.integration_events.where(direction: 'out').sole
    assert_equal [ 'processed', '200', payload['delivery_id'] ], [ log.state, log.result['status'], log.delivery_id ]
    refute_includes log.request.to_json, payload['run']['callback_token']

    # The same event again, and a second event for the same commit (reopening
    # also reloads the diff), trigger nothing new
    created = NotifyEvent.find_by!(event_key: 'pull_request.created', subject_type: 'PullRequest', subject_id: pull.id.to_s)
    assert_empty Cicd::Trigger.call(created)
    EventBus.publish('pull_request.push_code', actor: alice, subject: pull, team:, metadata: { head_sha: pull.head_sha })
    assert_equal 1, Checks::Run.pipelines.where(repo_id: repo.id).count
    assert_equal 1, integration.integration_events.where(direction: 'out').count
  end

  def test_a_new_commit_supersedes_unfinished_runs_and_reruns_are_idempotent
    repo, = setup_job
    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd supersede', user: alice)
    @receiver.take
    first = Checks::Run.pipelines.find_by!(pull_request_id: pull.id)
    job = first.integration_repo

    newer = Cicd::RunCreator.call(job:, checks: job.check_keys, head_sha: 'b' * 40, ref: first.ref, pull_request: pull,
                                  source: "event:itest-#{SecureRandom.hex(4)}", trigger_event: 'pull_request',
                                  trigger_reason: 'push_code')
    @receiver.take
    first.reload
    assert_equal %w[completed cancelled superseded], [ first.status, first.conclusion, first.reason ]
    assert_equal %w[cancelled cancelled], first.child_runs.pluck(:conclusion)
    assert_nil first.callback_token
    assert_equal 'queued', newer.status

    request_id = SecureRandom.uuid
    single = Cicd::Rerun.call(job:, pull_request: pull, mode: 'single', check_key: 'test', request_id:, user: alice)
    assert_equal single.id, Cicd::Rerun.call(job:, pull_request: pull, mode: 'single', check_key: 'test', request_id:, user: alice).id
    @receiver.take
    assert_equal [ 'ci/test' ], single.child_runs.pluck(:check_key)
    assert_equal 2, single.child_runs.sole.attempt, 'only the rerun check gets a new attempt'
    assert_equal 'rerun_single', single.trigger_reason
    failed = Cicd::Rerun.call(job:, pull_request: pull, mode: 'failed', request_id: SecureRandom.uuid, user: alice)
    @receiver.take
    assert_equal [ 'ci/lint' ], failed.child_runs.pluck(:check_key),
                 'lint was cancelled on this commit; test is running again'
    assert_nil Cicd::Rerun.call(job:, pull_request: pull, mode: 'failed', request_id: SecureRandom.uuid, user: alice),
               'every check is running now, so nothing is left to rerun'
    assert_raises(ArgumentError) { Cicd::Rerun.call(job:, pull_request: pull, mode: 'all', request_id: 'x', user: alice) }
  end

  def test_failed_deliveries_are_retried_then_the_run_ends_as_error
    repo, integration = setup_job(statuses: [ 500 ])
    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd retries', user: alice)

    attempts = Cicd::Dispatch::RETRY_DELAYS.size + 1
    @receiver.take(attempts)
    main = Checks::Run.pipelines.find_by!(pull_request_id: pull.id)
    assert_equal %w[completed error dispatch_failed], [ main.status, main.conclusion, main.reason ]
    assert_equal %w[error error], main.child_runs.pluck(:conclusion)
    assert_nil main.callback_token
    logs = integration.integration_events.where(direction: 'out').order(:id)
    assert_equal (1..attempts).to_a, logs.pluck(:attempts)
    assert(logs.all? { |log| log.state == 'failed' && log.result['status'] == '500' })
    assert_equal 500, main.dispatch['status']
  end

  def test_a_private_address_outside_the_allowlist_is_never_contacted
    repo, integration = setup_job(allowlisted: false)
    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd blocked', user: alice)

    main = Checks::Run.pipelines.find_by!(pull_request_id: pull.id)
    assert_equal %w[error dispatch_blocked], [ main.conclusion, main.reason ]
    log = integration.integration_events.where(direction: 'out').sole
    assert_equal [ 'failed', 'blocked' ], [ log.state, log.result['status'] ]
    assert_raises(Timeout::Error) { Timeout.timeout(0.5) { @receiver.requests.pop } }
  end

  def test_branch_pushes_trigger_push_jobs_unless_a_pull_request_covers_them
    repo, = setup_job(events: %w[push], branch_filters: %w[release/*])
    sha = 'c' * 40
    push(repo, 'release/1.0', sha)
    request = @receiver.take.first
    main = Checks::Run.pipelines.find_by!(repo_id: repo.id, head_sha: sha)
    assert_nil main.pull_request_id
    assert_equal 'refs/heads/release/1.0', main.ref
    assert_equal({ 'kind' => 'push', 'reason' => 'push' }, request[:payload]['trigger'].except('sender'))

    push(repo, 'feature/x', 'd' * 40)
    push(repo, 'release/1.0', sha, deleted: true)
    assert_equal 1, Checks::Run.pipelines.where(repo_id: repo.id).count, 'other branches and deletions trigger nothing'

    job = main.integration_repo
    job.update!(config: job.config.merge('events' => %w[pull_request push], 'branch_filters' => []))
    pull = IntegrationTests::Fixtures.pull_request(repo, title: 'itest cicd covered push', user: alice)
    @receiver.take
    push(repo, pull.source_branch, 'e' * 40)
    assert_not Checks::Run.pipelines.exists?(repo_id: repo.id, head_sha: 'e' * 40),
               'the open pull request triggers the job for its branch'
  end

  def test_outbound_url_rules
    open = Cicd::AllowedHosts.new('')
    loopback = Cicd::AllowedHosts.new('127.0.0.1')
    assert_raises(Cicd::OutboundUrl::Blocked) { Cicd::OutboundUrl.resolve!('http://127.0.0.1:9/hook', allowed_hosts: open) }
    assert_equal [ '127.0.0.1' ], Cicd::OutboundUrl.resolve!('http://127.0.0.1:9/hook', allowed_hosts: loopback)
    allow_all = Cicd::AllowedHosts.new('169.254.0.0/16 0.0.0.0/0')
    assert_raises(Cicd::OutboundUrl::Blocked) { Cicd::OutboundUrl.resolve!('http://169.254.169.254/', allowed_hosts: allow_all) }
    assert_equal [ '93.184.215.14' ], Cicd::OutboundUrl.resolve!('https://93.184.215.14/hook', allowed_hosts: open)
    %w[ftp://93.184.215.14/x http://user:pw@93.184.215.14/ not-a-url].each do |url|
      assert_raises(Cicd::OutboundUrl::Blocked, url) { Cicd::OutboundUrl.resolve!(url, allowed_hosts: open) }
    end
    assert Cicd::Trigger.branch_matches?([], 'any')
    assert Cicd::Trigger.branch_matches?(%w[main release/*], 'release/1/2')
    assert_not Cicd::Trigger.branch_matches?(%w[main], 'feature')
  end

  def test_ping_goes_to_a_trigger_url_on_the_address_that_answers
    _repo, integration = setup_job
    # The receiver listens on IPv4 only, like a Jenkins port published on 127.0.0.1
    stub_singleton_method(Cicd::OutboundUrl, :resolve!) { |*, **| [ '::1', '127.0.0.1' ] }
    begin
      assert Cicd::Dispatch.ping(integration).success?
      ping = @receiver.take.first
      assert_match %r{\APOST /hook\?token=itest }, ping[:request_line]
      assert_equal 'ping', ping[:payload]['event']
    ensure
      restore_singleton_method(Cicd::OutboundUrl, :resolve!)
    end
  end

  def test_listeners_only_subscribe_registered_events
    EventBus::Listeners::JOBS.each_key { |key| assert EventBus::Registry.fetch!(key) }
  end

  private

  def setup_job(statuses: [ 200 ], allowlisted: true, events: %w[pull_request], branch_filters: [])
    @receiver = Receiver.new(statuses)
    if allowlisted
      stub_singleton_method(Cicd::AllowedHosts, :current) { Cicd::AllowedHosts.new('127.0.0.1') }
      @allowlist_stubbed = true
    end
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'itest-cicd', user: alice)
    integration = Cicd::Integration.create!(provider: 'webhook', name: "itest #{SecureRandom.hex(3)}", scope_type: 'team',
                                            scope_id: team.id, base_url: @receiver.url, signing_secret: SIGNING_SECRET)
    integration.integration_repos.create!(repo:, binding_key: 'ci', trigger_path: '/hook?token=itest',
                                          config: { 'checks' => [ { 'key' => 'lint' }, { 'key' => 'test', 'name' => 'Tests' } ],
                                                    'events' => events, 'branch_filters' => branch_filters })
    [ repo, integration ]
  end

  def push(repo, branch, sha, deleted: false)
    Events::Factory.push(repo, alice.id, { ref: "refs/heads/#{branch}", before: 'a' * 40,
                                           after: deleted ? '0' * 40 : sha, commits: [] })
  end
end
