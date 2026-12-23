# frozen_string_literal: true

require 'test_helper'

# GitPushReceipt's status is the push pipeline's state machine (the diagram
# at the top of the model). It moves only through the named transitions: each
# one goes where it may, refuses where it may not, and sets what the recovery
# and cleanup jobs read. The jobs' own behaviour is in
# jobs/git/post_receive_job_test.rb and jobs/cleanup_jobs_test.rb.
class GitPushReceiptTest < ActiveSupport::TestCase
  self.use_transactional_tests = true

  CHANGES = "#{'a' * 40} #{'b' * 40} refs/heads/main\n"

  def receipt(status: 'prepared', **attributes)
    GitPushReceipt.create!({ push_id: SecureRandom.uuid, gl_repository: "repo-#{SecureRandom.hex(4)}",
      identifier: 'user-itest', raw_changes: '', status: }.merge(attributes))
  end

  test 'the vocabulary is the five statuses, three of them final' do
    assert_equal %w[prepared pending processed discarded missing_pre_receive], GitPushReceipt::STATUSES
    assert_equal %w[processed discarded missing_pre_receive], GitPushReceipt::ENDED_STATUSES
    assert_raises(ActiveRecord::RecordInvalid) { receipt(status: 'done') }
  end

  test 'mark_pending! moves a prepared receipt to pending with the stored changes' do
    record = receipt

    record.mark_pending!(changes: CHANGES, identifier: 'user-1', metadata: { 'protocol' => 'http' })

    record.reload
    assert_equal 'pending', record.status
    assert_equal CHANGES, record.raw_changes
    assert_equal 'user-1', record.identifier
    assert_equal 'http', record.metadata['protocol']
    assert_predicate record, :pending?
    assert_not record.prepared? || record.ended?
  end

  test 'mark_pending! refuses a receipt that is not prepared' do
    %w[pending processed discarded missing_pre_receive].each do |status|
      record = receipt(status:)
      error = assert_raises(ArgumentError) { record.mark_pending!(changes: CHANGES, identifier: 'user-1', metadata: {}) }

      assert_match(/#{status}, not prepared/, error.message)
      assert_equal status, record.reload.status
    end
  end

  test 'mark_processed! and discard! end the receipt with its timestamp' do
    processed = receipt(status: 'pending', last_error: 'IOError: interrupted')
    processed.mark_processed!
    assert_equal 'processed', processed.reload.status
    assert processed.processed_at
    assert_nil processed.last_error
    assert_predicate processed, :processed?
    assert_predicate processed, :ended?

    discarded = receipt(status: 'pending')
    discarded.discard!('Repository deleted')
    assert_equal 'discarded', discarded.reload.status
    assert discarded.processed_at
    assert_equal 'Repository deleted', discarded.last_error
    assert_predicate discarded, :ended?
  end

  test 'mark_missing_pre_receive records a callback that found no prepared row' do
    record = GitPushReceipt.new(push_id: SecureRandom.uuid)

    record.mark_missing_pre_receive(gl_repository: 'repo-1', raw_changes: CHANGES, identifier: 'user-1')
    record.save!

    assert_equal 'missing_pre_receive', record.status
    assert_predicate record, :missing_pre_receive?
    assert_predicate record, :ended?
    assert_equal 'repo-1', record.gl_repository
    assert_equal CHANGES, record.raw_changes
    assert_match(/pre-receive/, record.last_error)
  end

  test 'the prepared sweep discards only prepared receipts older than the age' do
    stale = receipt(created_at: 2.hours.ago)
    fresh = receipt(created_at: 30.minutes.ago)
    pending = receipt(status: 'pending', created_at: 2.hours.ago)

    GitPushReceipt.discard_prepared_older_than!(1.hour, reason: 'No post-receive callback')

    assert_equal 'discarded', stale.reload.status
    assert stale.processed_at
    assert_equal 'No post-receive callback', stale.last_error
    assert_equal 'prepared', fresh.reload.status
    assert_nil fresh.processed_at
    assert_equal 'pending', pending.reload.status
  end

  test 'the scopes: pending is what recovery re-enqueues, ended is what cleanup deletes' do
    records = GitPushReceipt::STATUSES.index_with { |status| receipt(status:, created_at: 2.days.ago) }
    within = ->(scope) { scope.where(id: records.values).pluck(:id) }

    assert_equal [ records['prepared'].id ], within.(GitPushReceipt.prepared)
    assert_equal [ records['pending'].id ], within.(GitPushReceipt.pending)
    assert_equal %w[processed discarded missing_pre_receive].map { |status| records[status].id }.sort, within.(GitPushReceipt.ended).sort
  end
end
