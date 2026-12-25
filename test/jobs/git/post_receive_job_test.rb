# frozen_string_literal: true

require 'test_helper'

class Git::PostReceiveJobTest < ActiveSupport::TestCase
  self.use_transactional_tests = true

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    @push_adapter = Git::PostReceiveJob.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    Git::PostReceiveJob.queue_adapter = ActiveJob::Base.queue_adapter
    setup_release_test_context
    @changes = "#{'a' * 40} #{'b' * 40} refs/heads/main\n"
  end

  teardown do
    Git::PostReceiveJob.queue_adapter = @push_adapter if @push_adapter
    ActiveJob::Base.queue_adapter = @adapter
    teardown_release_test_context
  end

  def with_stub(klass, method, value)
    stub_singleton_method(klass, method) { |*args| value.respond_to?(:call) ? value.call(*args) : value }
    yield
  ensure
    restore_singleton_method(klass, method)
  end

  def receipt(changes = @changes, **attributes)
    GitPushReceipt.create!({ push_id: SecureRandom.uuid, gl_repository: @repo.gl_repository,
      identifier: "user-#{@user.id}", raw_changes: changes, status: 'pending',
      metadata: { bulk_push_refs_threshold: 10, protocol: 'http' }, initialized: true }.merge(attributes))
  end

  def body(record)
    { 'push_id' => record.push_id, 'gl_repository' => record.gl_repository,
      'identifier' => record.identifier, 'changes' => @changes, 'protocol' => 'http' }
  end

  test 'complete push is persisted and enqueues one standard job, not one per ref' do
    record = receipt('', status: 'prepared')
    payload = body(record).merge('changes' => (1..51).map { |i| "#{'a' * 40} #{'b' * 40} refs/heads/b#{i}\n" }.join)
    with_stub(SystemSetting, :get, ->(section, key) {
      assert_equal :limits, section
      assert_equal :bulk_push_refs_threshold, key
      25
    }) { Git::ReceivePushService.call(payload) }
    assert_equal 51, record.reload.updates.size
    assert_equal 25, record.metadata.fetch('bulk_push_refs_threshold')
    jobs = ActiveJob::Base.queue_adapter.enqueued_jobs.select { |j| j[:job] == Git::PostReceiveJob }
    assert_equal 1, jobs.size
    assert_equal [record.id], jobs.first[:args]
    with_stub(SystemSetting, :get, 100) do
      Git::ReceivePushService.call(payload)
      assert_equal 25, record.reload.metadata.fetch('bulk_push_refs_threshold')
      assert record.bulk_push?, 'retries must use the original threshold snapshot'
    end
  end

  test 'queue outage leaves complete pending recovery record' do
    record = receipt('', status: 'prepared')
    with_stub(Git::PostReceiveJob, :perform_later, ->(*) { raise IOError, 'queue down' }) do
      assert_raises(IOError) { Git::ReceivePushService.call(body(record)) }
    end
    assert_equal @changes, record.reload.raw_changes
    assert_equal 'pending', record.status
    assert_match(/queue down/, record.last_error)
    Git::RecoverPushesJob.perform_now
    assert_not_nil record.reload.enqueued_at
  end

  # /allowed prepared the receipt, /post_receive never came: past its hour
  # (Git::RecoverPushesJob::PREPARED_TIMEOUT) it ends as discarded instead of
  # staying prepared forever; a younger one may still get its callback
  test 'a receipt still prepared after an hour is discarded, a fresh one is left alone' do
    stale = receipt('', status: 'prepared', created_at: Git::RecoverPushesJob::PREPARED_TIMEOUT.ago - 1.minute)
    fresh = receipt('', status: 'prepared', created_at: 1.minute.ago)

    Git::RecoverPushesJob.perform_now

    assert_equal 'discarded', stale.reload.status
    assert stale.processed_at
    assert_match(/post-receive/i, stale.last_error)
    assert_equal 'prepared', fresh.reload.status
    assert_nil fresh.processed_at
    # The sweep re-enqueues every pending receipt of the database, other
    # lanes' included; what matters is that neither of these two was queued
    requeued = ActiveJob::Base.queue_adapter.enqueued_jobs.select do |job|
      job[:job] == Git::PostReceiveJob && [ stale.id, fresh.id ].include?(job[:args].first)
    end
    assert_empty requeued
  end

  test 'aborted enqueue is a failure, not a successful acknowledgement' do
    record = receipt('', status: 'prepared')
    with_stub(Git::PostReceiveJob, :perform_later, false) do
      assert_raises(IOError) { Git::ReceivePushService.call(body(record)) }
    end
    assert_match(/aborted/, record.reload.last_error)
  end

  test 'same push id cannot replace changes or repository' do
    record = receipt
    assert_raises(ArgumentError) { Git::ReceivePushService.call(body(record).merge('changes' => @changes.sub('main', 'other'))) }
    assert_raises(ArgumentError) { Git::ReceivePushService.call(body(record).merge('gl_repository' => 'repo-99999')) }
    assert_equal @changes, record.reload.raw_changes
  end

  test 'missing snapshot is durable and cannot silently manufacture history' do
    payload = body(receipt).merge('push_id' => SecureRandom.uuid)
    assert_raises(ArgumentError) { Git::ReceivePushService.call(payload) }
    assert_equal 'missing_pre_receive', GitPushReceipt.find_by!(push_id: payload['push_id']).status
  end

  test 'inclusive thresholds count mixed user refs, excluding noops and internal refs' do
    [9, 10, 11].each do |count|
      lines = (1..count).map { |i| "#{'0' * 40} #{'b' * 40} refs/#{i.even? ? 'tags' : 'heads'}/r#{i}\n" }
      lines << "#{'a' * 40} #{'a' * 40} refs/heads/noop\n"
      lines << "#{'a' * 40} #{'b' * 40} refs/pull/1/head\n"
      record = receipt(lines.join)
      assert_equal count, record.user_updates.size
      assert_equal count >= 10, record.bulk_push?
      record.metadata['bulk_push_refs_threshold'] = 20
      assert_not record.bulk_push?
      record.metadata['bulk_push_refs_threshold'] = 5
      assert record.bulk_push?
    end
  end

  test 'failure rolls back current ref and its outbox then resumes without replaying completed refs' do
    record = receipt(@changes + @changes.sub('main', 'topic'))
    calls = []
    fail_once = true
    processor = Object.new
    processor.define_singleton_method(:call) do |_repo, _user, _old, _new, ref, options|
      options[:push_receipt].defer_job(Repo::StatsJob, 'count_repo_size', _repo.id)
      if ref.end_with?('topic') && fail_once
        fail_once = false
        raise IOError, 'interrupted'
      end
      calls << ref
    end
    with_stub(Git::PushService, :new, ->(*) { processor }) do
      assert_raises(IOError) { Git::PostReceiveJob.perform_now(record.id) }
      assert_equal 1, record.reload.cursor
      assert_equal 1, record.tasks.count
      Git::PostReceiveJob.perform_now(record.id)
      Git::PostReceiveJob.perform_now(record.id)
    end
    assert_equal %w[refs/heads/main refs/heads/topic], calls
    assert_equal 3, record.tasks.count # one per ref plus shared commit work
    assert_equal 'processed', record.reload.status
  end

  test 'outbox executes a child once even when wrapper is delivered twice' do
    record = receipt
    record.reset_task_sequence!
    record.defer_job(Repo::StatsJob, 'count_repo_size', @repo.id)
    task = record.tasks.first
    calls = 0
    worker = Object.new
    worker.define_singleton_method(:perform_now) { calls += 1 }
    with_stub(ActiveJob::Base, :deserialize, worker) do
      Git::PushTaskJob.perform_now(task.id)
      Git::PushTaskJob.perform_now(task.id)
    end
    assert_equal 1, calls
    assert_not_nil task.reload.completed_at
  end

  # skip_ci drops the CI listener only (a push's CI comes from
  # Cicd::PushTriggerJob); the backup mark is a listener like any other
  test 'receipt event and notification jobs persist inside the ref transaction' do
    record = receipt
    @repo.define_singleton_method(:default_branch) { "main" }
    record.with_lock do
      record.reset_task_sequence!
      event = Event.create!(repo: @repo, author: @user, action: Event::PUSHED,
        data: { ref: 'refs/heads/main', before: 'a' * 40, after: 'b' * 40, commits: [] },
        options: { push_receipt: record, skip_ci: true, suppress_hooks: true })
      assert_equal 'refs/heads/main', Event.find(event.id).event_data[:ref]
      assert_equal 1, NotifyEvent.where(subject: event).count
      assert_equal ['EventBus::FanoutJob', 'Git::MarkRepoChangedJob'], record.tasks.map { |t| t.payload['job_class'] }
    end
  end

  # A bulk push publishes no repo.push_code (one summary event, no push
  # notifications), so Git::MarkRepoChangedJob never runs for it: the job
  # marks the backup schedule itself
  test 'a bulk push marks the repository for the backup schedule' do
    bulk = (1..10).map { |i| "#{'0' * 40} #{'b' * 40} refs/heads/b#{i}\n" }.join
    # /post_receive creates the receipt uninitialized: the summary event and
    # the mark are written by the job's first pass
    record = receipt(bulk, initialized: false)
    processor = Object.new
    processor.define_singleton_method(:call) { |*| }
    with_stub(Git::PushService, :new, ->(*) { processor }) do
      Git::PostReceiveJob.perform_now(record.id)
    end

    assert_equal 'processed', record.reload.status
    assert_not_nil RepoBackup.find_by(repo_id: @repo.id)&.changed_at
  ensure
    RepoBackup.where(repo_id: @repo.id).delete_all
  end

  test 'a push to a deleted repository is discarded instead of retried' do
    record = receipt(gl_repository: "repo-#{Repo.maximum(:id).to_i + 1000}")

    Git::PostReceiveJob.perform_now(record.id)

    record.reload
    assert_equal 'discarded', record.status
    assert record.processed_at
    assert_equal 0, record.cursor
  end

  # A push receipt left over from a removed feature names a subject type
  # that no longer exists
  test 'a receipt of another subject type is discarded instead of retried' do
    record = receipt(gl_repository: 'legacy-99999')

    Git::PostReceiveJob.perform_now(record.id)

    record.reload
    assert_equal 'discarded', record.status
    assert record.processed_at
    assert_equal 0, record.cursor
  end

  test 'duplicate ref changes are rejected without truncation' do
    assert_raises(ArgumentError) { GitPushReceipt.parse_changes(@changes * 2) }
  end
end
