# frozen_string_literal: true

require 'test_helper'

# RepoImport (app/models/concerns/repo_import.rb): the state of one repository
# import is a single cache entry moved by named transitions. The entry, the
# in_fetch answer the policies read and the import_state an operator reads;
# the jobs' end-to-end behaviour is in integration/repos/transfer_import_test.rb.
# The records are never saved: the tests build them with the attributes the
# concern reads and stub what it calls after a success.
class RepoImportTest < ActiveSupport::TestCase
  setup do
    @id = 10_000_000 + SecureRandom.rand(1_000_000)
    Rails.cache.delete("repo_import:#{@id}")
  end

  teardown do
    Rails.cache.delete("repo_import:#{@id}")
    restore_singleton_method(Sidekiq::Queue, :new)
  end

  def repo(**attributes)
    Repo.new({ id: @id, import_url: 'https://example.com/source.git' }.merge(attributes))
  end

  test 'start_import writes a waiting entry the policies read as in fetch' do
    record = repo
    assert_not record.in_fetch, 'nothing is known of an import without an entry'

    record.start_import(jid: 'job-1')

    assert_equal 'waiting', record.import_status
    assert_equal 'job-1', record.import_jid
    assert_equal 0, record.import_entry['attempts']
    assert_nil record.import_error
    assert record.in_fetch
    assert_equal({ state: 1, state_text: 'Waiting', message: nil }, record.import_state)
    assert_not record.import_entry.key?('url'), 'the source URL (it may carry credentials) is not kept'
  end

  test 'import_started! moves the entry to in progress and counts every run' do
    record = repo
    record.start_import(jid: 'job-1')
    record.import_started!
    assert_equal 'in_progress', record.import_status
    assert_equal 1, record.import_entry['attempts']
    assert_equal 'job-1', record.import_jid, 'the job id stays for cancel_import'
    assert record.in_fetch
    assert_equal({ state: 2, state_text: 'In progress', message: nil }, record.import_state)

    record.import_started!
    assert_equal 2, record.import_entry['attempts'], 'a re-delivered job is one more attempt'

    Rails.cache.delete(record.import_cache_key)
    bare = repo
    bare.import_started!
    assert_equal 'in_progress', bare.import_status, 'an entry that expired while the job waited is written anew'
    assert_equal 1, bare.import_entry['attempts']
  end

  test 'fail_import! ends the import with its error code and message' do
    record = repo
    record.start_import(jid: 'job-1')
    record.import_started!
    record.fail_import!('host_error')

    assert_equal 'failed', record.import_status
    assert_equal 'host_error', record.import_error
    assert_not record.in_fetch
    assert_equal({ state: 4, state_text: 'Import failed',
                   message: RepoImport::ERROR_MESSAGES['host_error'] }, record.import_state)
  end

  test 'a forbidden source URL fails the import before anything is queued' do
    record = repo
    record.fail_import!('host_error')

    assert_equal 'failed', record.import_status
    assert_nil record.import_jid
    assert_equal 4, record.import_state[:state]
  end

  test 'after_fetch_failed reduces the job error to an error code' do
    {
      'fatal: unable to access: Could not resolve host: example.com' => 'network_error',
      'remote: Invalid username or password' => 'account_error',
      'fatal: could not read Username for something' => 'account_error',
      'host_error' => 'host_error',
      'error: RPC failed; did not send all necessary objects' => 'not_support_shallow',
      'fatal: the remote end hung up unexpectedly' => 'fetch_failed'
    }.each do |message, code|
      record = repo
      record.import_started!
      record.after_fetch_failed(message)
      assert_equal code, record.import_error, message
      assert_equal 'failed', record.import_status
      assert_equal RepoImport::ERROR_MESSAGES.fetch(code, 'Failed to fetch code'), record.import_state[:message], message
    end
  end

  test 'after_fetch_succeed completes the entry and stamps the push' do
    record = repo
    record.import_started!
    updated = {}
    record.define_singleton_method(:update) { |attributes| updated.replace(attributes) }
    record.define_singleton_method(:reload_repository) { }
    empty = Object.new
    empty.define_singleton_method(:empty?) { true }
    record.define_singleton_method(:repository) { empty }

    record.after_fetch_succeed

    assert_equal 'completed', record.import_status
    assert_nil record.import_error
    assert_not record.in_fetch
    assert_equal({ state: 3, state_text: 'Import completed', message: nil }, record.import_state)
    assert updated.key?(:last_push_at), 'a fetch that changed refs is the repository\'s first push'

    record.after_fetch_succeed(refs_changed: false)
    assert_not updated.key?(:last_push_at), 'an unchanged fetch only touches the activity time'
  end

  test 'import_state falls back to the repository row once the entry has expired' do
    pushed = repo(last_push_at: 1.day.ago)
    assert_equal({ state: 3, state_text: 'Import completed', message: nil }, pushed.import_state)

    fresh = repo(created_at: 10.seconds.ago)
    fresh.define_singleton_method(:persisted?) { true }
    assert_equal 1, fresh.import_state[:state], 'the grace minute after the row was created'

    old = repo(created_at: 2.hours.ago)
    old.define_singleton_method(:persisted?) { true }
    assert_equal({ state: 4, state_text: 'Import failed', message: 'Failed to fetch code' }, old.import_state)

    invalid = repo
    invalid.errors.add(:import_url, 'is forbidden')
    assert_equal 'Import url is forbidden', invalid.import_state[:message]

    assert_nil repo(import_url: '').import_state
  end

  test 'cancel_import removes a still-queued job with the entry, nothing else' do
    found = nil
    job = Object.new
    job.define_singleton_method(:delete) { true }
    stub_singleton_method(Sidekiq::Queue, :new) do |name|
      Object.new.tap { |queue| queue.define_singleton_method(:find_job) { |jid| name == found ? job : nil } }
    end

    none = repo
    assert_equal false, none.cancel_import

    record = repo(last_push_at: 1.minute.ago)
    record.start_import(jid: 'job-1')
    assert_equal false, record.cancel_import, 'the job is not in any import queue'
    assert_equal 'waiting', record.import_status

    found = Repository::ImportInternalJob.queue_name
    assert_equal false, record.cancel_import, 'a repository that received a push is kept'
    assert_nil record.import_status, 'the entry goes with the job'

    never_pushed = repo
    never_pushed.start_import(jid: 'job-1')
    destroyed = false
    never_pushed.define_singleton_method(:destroy) { destroyed = true }
    never_pushed.cancel_import
    assert destroyed, 'a repository that never received a push is destroyed with its import'
  end
end
