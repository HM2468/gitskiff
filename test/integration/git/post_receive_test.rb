# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'socket'
require 'net/http'

# Real UpdaterWithHooks -> signed /allowed + /post_receive. The integration
# callback proxy must forward both endpoints, including protocol=web.
class PostReceiveIntegrationTest < ActiveSupport::TestCase
  setup do
    begin
      TCPSocket.new('127.0.0.1', ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i).close
    rescue Errno::ECONNREFUSED
      skip 'integration Gitaly is not running'
    end
    @adapter = ActiveJob::Base.queue_adapter
    @push_adapter = Git::PostReceiveJob.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    Git::PostReceiveJob.queue_adapter = ActiveJob::Base.queue_adapter
    IntegrationTests::RailsServer.ensure_running!
    setup_release_test_context
    @bare = File.join(Settings.gitskiff.repos_path, "#{@repo.disk_path}.git")
    FileUtils.mkdir_p(@bare)
    git('init', '--bare', '--initial-branch=main', @bare)
    tree = git('--git-dir', @bare, 'mktree')
    @oid = git('--git-dir', @bare, 'commit-tree', tree, '-m', 'Initial fixture')
    git('--git-dir', @bare, 'update-ref', 'refs/heads/main', @oid)
    @repo.update_column(:default_branch, 'main')
  end

  teardown do
    Git::PostReceiveJob.queue_adapter = @push_adapter if @push_adapter
    ActiveJob::Base.queue_adapter = @adapter if @adapter
    teardown_release_test_context if @user
  end

  def git(*args)
    env = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1',
      'GIT_AUTHOR_NAME' => 'Fixture', 'GIT_COMMITTER_NAME' => 'Fixture',
      'GIT_AUTHOR_EMAIL' => @user.email, 'GIT_COMMITTER_EMAIL' => @user.email }
    output, error, status = Open3.capture3(env, 'git', *args, stdin_data: '')
    assert status.success?, error
    output.strip
  end

  def callback(path, body)
    path = "/api/v1/internal/#{path}"
    raw = body.to_json
    timestamp = Time.now.to_i.to_s
    nonce = SecureRandom.hex(16)
    request = Net::HTTP::Post.new(path)
    request['Content-Type'] = 'application/json'
    request['X-Internal-Timestamp'] = timestamp
    request['X-Internal-Nonce'] = nonce
    request['X-Internal-Signature'] = Gitskiff::Auth::InternalSigner.compute_signature(
      Settings.gitskiff.internal_token, method: 'POST', path:, timestamp:, nonce:, body: raw)
    request.body = raw
    response = Net::HTTP.start('127.0.0.1', IntegrationTests::RailsServer::PORT) { |http| http.request(request) }
    assert_equal '200', response.code, response.body
    JSON.parse(response.body)
  end

  def receive(changes, limits: nil)
    payload = { push_id: SecureRandom.uuid, gl_repository: @repo.gl_repository, changes:, protocol: 'http', user_id: @user.id.to_s }
    assert callback('allowed', payload)['status']
    changes.each_line do |line|
      _old, target, ref = line.split
      if GitObject.blank_ref?(target)
        git('--git-dir', @bare, 'update-ref', '-d', ref)
      else
        git('--git-dir', @bare, 'update-ref', ref, target)
      end
    end
    payload[:identifier] = "user-#{@user.id}"
    assert callback('post_receive', payload)['reference_counter_decreased']
    receipt = GitPushReceipt.find_by!(push_id: payload[:push_id])
    receipt.update!(metadata: receipt.metadata.merge(limits)) if limits
    yield receipt if block_given?
    Git::PostReceiveJob.perform_now(receipt.id)
    receipt.reload
  end

  test 'a pruned baseline object does not block receipt processing or commit work' do
    tree = git('--git-dir', @bare, 'mktree')
    tip = git('--git-dir', @bare, 'commit-tree', tree, '-p', @oid, '-m', 'Push after pruning')
    record = receive("#{@oid} #{tip} refs/heads/main\n") do |receipt|
      receipt.update!(baseline_oids: receipt.baseline_oids + ['f' * 40])
    end

    assert_equal 'processed', record.status
    assert_equal 1, Event.find_by!(source_key: "push:#{record.id}:ref:refs/heads/main").commits_count
    assert_nothing_raised { Git::PushCommitsJob.perform_now(record.id) }
  end

  test 'a branch update repairs a missing branch record and a stale receipt does not recreate it' do
    tree = git('--git-dir', @bare, 'mktree')
    tip = git('--git-dir', @bare, 'commit-tree', tree, '-p', @oid, '-m', 'Update main')
    newer_tip = git('--git-dir', @bare, 'commit-tree', tree, '-p', tip, '-m', 'Advance main')

    assert_not @repo.branches.without_deleted.exists?(name: 'main')
    record = receive("#{@oid} #{tip} refs/heads/main\n")
    assert_equal 'processed', record.status
    assert_equal tip, @repo.branches.without_deleted.find_by!(name: 'main').commit_sha

    ref = 'refs/heads/stale'
    git('--git-dir', @bare, 'update-ref', ref, tip)
    record = receive("#{tip} #{newer_tip} #{ref}\n") do
      git('--git-dir', @bare, 'update-ref', '-d', ref)
    end
    assert_equal 'processed', record.status
    assert_not @repo.branches.without_deleted.exists?(name: 'stale')
  end

  test 'one configurable bulk threshold controls activities and hooks and retains per-branch CI' do
    [10, 20].each do |threshold|
      changes = (1..10).map { |i| "#{GitObject::BLANK_SHA} #{@oid} refs/heads/threshold-#{threshold}-#{i}\n" }.join
      before = Event.where(repo: @repo).count
      record = receive(changes, limits: { 'bulk_push_refs_threshold' => threshold })
      assert_equal threshold == 10 ? 1 : 10, Event.where(repo: @repo).count - before
      notifications = NotifyEvent.where(repo: @repo).order(:id).last(10)
      assert_equal threshold == 10 ? 0 : 10, notifications.size
      assert notifications.all? { |event| !!event.metadata['suppress_push_hooks'] == (threshold == 10) }
      assert_equal 10, record.tasks.where("payload->>'job_class' = ?", 'Cicd::PushTriggerJob').count
    end
  end

  test 'commit details cap at 20 with true count and updates and deletions retain their own effects' do
    tree = git('--git-dir', @bare, 'mktree')
    tip = @oid
    27.times { |i| tip = git('--git-dir', @bare, 'commit-tree', tree, '-p', tip, '-m', "New commit #{i}") }
    record = receive("#{GitObject::BLANK_SHA} #{tip} refs/heads/history\n")
    event = Event.where(repo: @repo).order(:id).last
    assert_equal 27, event.commits_count
    assert_equal 20, event.event_data[:commits].size
    assert_equal tip, event.event_data[:commits].first[:id]
    assert_equal 1, record.tasks.where("payload->>'job_class' = ?", 'Git::PushCommitsJob').count
    task = record.tasks.find_by!("payload->>'job_class' = ?", 'Git::PushCommitsJob')
    2.times { Git::PushTaskJob.perform_now(task.id) }
    assert_not_nil task.reload.completed_at
    assert_equal 1, Event.where(repo: @repo).where(source_key: "push:#{record.id}:ref:refs/heads/history").count
    record = receive("#{tip} #{@oid} refs/heads/history\n")
    assert_equal 1, record.tasks.where("payload->>'job_class' = ?", 'PullRequest::UpdateJob').count
    assert_equal 1, record.tasks.where("payload->>'job_class' = ?", 'Repo::CodeOwnerJob').count
    assert_equal @oid, @repo.branches.without_deleted.find_by!(name: 'history').commit_sha
    record = receive("#{@oid} #{GitObject::BLANK_SHA} refs/heads/history\n")
    assert_equal 0, record.tasks.where("payload->>'job_class' = ?", 'Cicd::PushTriggerJob').count
    assert_not @repo.branches.without_deleted.exists?(name: 'history')
    assert Event.where(repo: @repo).order(:id).last.rm_ref?
  end

  test 'real refs at 9, 10 and 11 dispatch completely and duplicate callbacks do not duplicate effects' do
    [9, 10, 11].each do |count|
      changes = (1..count).map do |index|
        "#{GitObject::BLANK_SHA} #{@oid} refs/#{index.even? ? 'tags' : 'heads'}/push-#{count}-#{index}\n"
      end.join
      push_id = SecureRandom.uuid
      payload = { push_id:, gl_repository: @repo.gl_repository, changes:, protocol: 'web', user_id: @user.id.to_s }
      assert callback('allowed', payload)['status']
      changes.each_line do |line|
        _old, target, ref = line.split
        git('--git-dir', @bare, 'update-ref', ref, target)
      end
      payload[:identifier] = "user-#{@user.id}"
      2.times { assert callback('post_receive', payload)['reference_counter_decreased'] }
      record = GitPushReceipt.find_by!(push_id:)
      received_at = Time.utc(2026, 1, 1, 23, 59, 59)
      record.update_column(:created_at, received_at)
      before = Event.where(repo: @repo).count
      2.times { Git::PostReceiveJob.perform_now(record.id) }
      events = Event.where(repo: @repo).order(:id).offset(before)
      assert_equal count >= 10 ? 1 : count, events.count
      assert events.all? { |event| event.created_at.to_i == received_at.to_i }
      assert events.all? { |event| event.source_key.start_with?("push:#{record.id}:") }
      calendar = Activities::ContributionCalendar.new(
        Activities::VisibleScope.new(@user, author: @user).resolve.where(id: events.select(:id)), year: 2026, timezone: 'Asia/Shanghai')
      assert_equal count >= 10 ? 1 : count, calendar.call[:contributions]['2026-01-02']
      assert_equal count, record.reload.cursor
      assert_equal count, record.user_updates.count
      if count >= 10
        assert events.first.bulk_push?
        assert_equal count, events.first.event_data[:ref_count]
        assert_equal 0, events.first.commits_count
      else
        assert events.all? { |event| !event.bulk_push? && event.event_data[:commits].to_a.empty? }
      end
      record.user_updates.select { |u| u['ref'].start_with?('refs/heads/') }.each do |update|
        branch = @repo.branches.without_deleted.find_by!(name: GitObject.ref_name(update['ref']))
        assert_equal update['newrev'], branch.commit_sha
      end
      assert_equal (count + 1) / 2, record.tasks.where("payload->>'job_class' = ?", 'Cicd::PushTriggerJob').count
    end
  end

  test 'web branch creation is delivered once by hook, with existing history excluded' do
    @repo.repository.raw_repository.add_branch('from-web', user: @user, target: @oid)
    receipts = GitPushReceipt.where(gl_repository: @repo.gl_repository)
    assert_equal 1, receipts.count
    receipt = receipts.first
    assert_equal 'pending', receipt.status
    assert_equal 'web', receipt.metadata['protocol']
    assert_includes receipt.baseline_oids, @oid
    assert_equal ['refs/heads/from-web'], receipt.updates.map { |u| u['ref'] }
    # Other lanes' web writes reach the same Rails server, so count this receipt's job only
    assert_equal 1, ActiveJob::Base.queue_adapter.enqueued_jobs.count { |j| j[:job] == Git::PostReceiveJob && j[:args] == [ receipt.id ] }
    2.times { Git::PostReceiveJob.perform_now(receipt.id) }
    events = Event.where(repo: @repo, action: Event::PUSHED)
    assert_equal 1, events.count
    assert_empty events.first.event_data[:commits]
    assert_equal @oid, @repo.branches.without_deleted.find_by!(name: 'from-web').commit_sha
    assert_equal 1, receipt.tasks.where("payload->>'job_class' = ?", 'Cicd::PushTriggerJob').count
    assert_equal 1, NotifyEvent.where(subject: events.first).count
  end

  # Opt-in measurement, never a timing assertion in the normal test suite.
  # Uses a real HTTP gate and real receive-pack; child jobs run serially in
  # this test process, so drain_seconds is not a production Sidekiq benchmark.
  # Defined only when opted in (BULK_PUSH_ACCEPTANCE=1, see docs/post_receive.md),
  # so the normal suite neither runs nor skips it.
  if ENV['BULK_PUSH_ACCEPTANCE'] == '1'
    test 'bulk HTTP push acceptance records latency and drains every ref' do
      count = Integer(ENV.fetch('BULK_PUSH_REFS', '1482'))
      assert_operator count, :>=, 10
      port = Integer(ENV.fetch('BULK_PUSH_GATE_PORT', '9996'))
      token = @user.personal_access_tokens.create!(name: 'bulk-acceptance', scopes: ['repo:write'], expiry: 'never')
      client = Dir.mktmpdir('bulk-client-')
      results = []
      monotonic = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }
      env = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1', 'GIT_TERMINAL_PROMPT' => '0',
        'GIT_AUTHOR_NAME' => 'Fixture', 'GIT_COMMITTER_NAME' => 'Fixture',
        'GIT_AUTHOR_EMAIL' => @user.email, 'GIT_COMMITTER_EMAIL' => @user.email }
      invoke = lambda do |*args, input: ''|
        output, status = Open3.capture2e(env, 'git', '--git-dir', client, *args, stdin_data: input)
        assert status.success?, output.gsub(token.raw_token, '[redacted]')
        output.strip
      end
      invoke.call('init', '--bare', '--quiet', client)
      invoke.call('fetch', '--quiet', @bare, 'refs/heads/main:refs/heads/main')
      url = "http://#{ERB::Util.url_encode(@user.username)}:#{ERB::Util.url_encode(token.raw_token)}@127.0.0.1:#{port}/#{@repo.path_with_namespace}.git"
      invoke.call('remote', 'add', 'acceptance', url)
      %w[shared new-history].each do |mode|
        refs = count.times.map do |i|
          target = mode == 'shared' ? @oid : invoke.call('commit-tree', "#{@oid}^{tree}", '-p', @oid, '-m', "Bulk commit #{i}")
          "create refs/heads/bulk-#{mode}-#{i} #{target}\n"
        end
        invoke.call('update-ref', '--stdin', input: refs.join)
        previous = GitPushReceipt.where(gl_repository: @repo.gl_repository).pluck(:id)
        samples = []
        stop = Queue.new
        sampler = Thread.new do
          while stop.empty?
            started = monotonic.call
            begin
              response = Net::HTTP.start('127.0.0.1', IntegrationTests::RailsServer::PORT, open_timeout: 2, read_timeout: 10) do |http|
                http.get("/#{@repo.path_with_namespace}")
              end
              samples << { seconds: monotonic.call - started, status: response.code.to_i }
            rescue => error
              samples << { seconds: monotonic.call - started, error: error.class.name }
            end
            sleep 0.2
          end
        end
        begin
          started = monotonic.call
          invoke.call('push', '--quiet', 'acceptance', "refs/heads/bulk-#{mode}-*:refs/heads/bulk-#{mode}-*")
          pushed = monotonic.call
          receipt = GitPushReceipt.where(gl_repository: @repo.gl_repository).where.not(id: previous).sole
          assert_equal count, receipt.user_updates.size
          Git::PostReceiveJob.perform_now(receipt.id)
          dispatched = monotonic.call
          receipt.tasks.find_each { |task| Git::PushTaskJob.perform_now(task.id) }
          drained = monotonic.call
          assert_equal count, receipt.reload.cursor
          assert_equal 0, receipt.tasks.where(completed_at: nil).count
          assert_equal count, @repo.branches.without_deleted.where('name LIKE ?', "bulk-#{mode}-%").count
          events = Event.where(repo: @repo, action: Event::PUSHED)
          assert_equal results.size + 1, events.count
          assert_equal count, events.order(:id).last.event_data[:ref_count]
          assert_equal count, receipt.tasks.where("payload->>'job_class' = ?", 'Cicd::PushTriggerJob').count
          results << { mode:, refs: count, push_seconds: pushed - started, dispatch_seconds: dispatched - pushed,
            drain_seconds: drained - dispatched, tasks: receipt.tasks.count, page_samples: samples }
        ensure
          stop << true
          sampler.join
        end
        assert samples.any?, 'no page latency samples collected'
        assert samples.all? { |sample| sample[:status]&.between?(200, 399) }, samples.inspect
      end
      report = { measured_at: Time.now.utc.iso8601, worker_mode: 'serial perform_now of durable tasks', results: }
      path = ENV.fetch('BULK_PUSH_REPORT', Rails.root.join('tmp/bulk-push-acceptance.json').to_s)
      File.write(path, JSON.pretty_generate(report))
      puts "Bulk push report: #{path}"
    ensure
      token&.delete
      FileUtils.rm_rf(client) if client
    end
  end
end
