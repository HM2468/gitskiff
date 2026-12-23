# frozen_string_literal: true

require 'test_helper'

# Retention / cleanup jobs: EventBus::DeliveryCleanupJob, EventBus::InboxCleanupJob,
# Git::TrashCleanupJob, Git::PushReceiptCleanupJob, Files::CleanOrphansJob,
# Files::CleanupUploadsJob, Files::DestroyAttachmentsJob.
# They delete globally, so the file runs in the settings stage (alone); each
# case still builds rows of its own and asserts only on those. Ages are set
# relative to the effective SystemSetting :retention values, one day past or
# one day short of the threshold (PushReceiptCleanupJob has no setting: its
# RETENTION constant). The Files jobs talk to the stack's MinIO.
class CleanupJobsTest < IntegrationTests::TestCase
  def retention(field) = SystemSetting.get(:retention, field)

  def notify_event(created_at:)
    NotifyEvent.create!(event_key: 'itest.cleanup', occurred_at: created_at, created_at:)
  end

  def delivery(event, channel:, created_at:, **attrs)
    NotifyDelivery.create!(notify_event: event, channel:, idempotency_key: "itest-cleanup-#{SecureRandom.hex(8)}",
                           created_at:, **attrs)
  end

  # ---- EventBus::DeliveryCleanupJob --------------------------------------

  def test_delivery_cleanup_drops_old_deliveries_logs_and_orphaned_events
    old = (retention(:notify_delivery_days) + 1).days.ago
    fresh = (retention(:notify_delivery_days) - 1).days.ago

    old_event   = notify_event(created_at: old)
    old_webhook = delivery(old_event, channel: 'webhook', created_at: old)
    old_log     = NotifyLog.create!(notify_delivery: old_webhook)
    old_email   = delivery(old_event, channel: 'email', created_at: old)

    # An old event still referenced by an inbox row survives with that row
    kept_event = notify_event(created_at: old)
    inbox_row  = delivery(kept_event, channel: 'database', created_at: old)
    delivery(kept_event, channel: 'email', created_at: old)

    fresh_event   = notify_event(created_at: fresh)
    fresh_webhook = delivery(fresh_event, channel: 'webhook', created_at: fresh)

    EventBus::DeliveryCleanupJob.perform_now

    assert_not NotifyDelivery.exists?(old_webhook.id)
    assert_not NotifyDelivery.exists?(old_email.id)
    assert_not NotifyLog.exists?(old_log.id)
    assert_not NotifyEvent.exists?(old_event.id), 'an event no delivery refers to is dropped'
    assert NotifyDelivery.exists?(inbox_row.id), 'inbox rows belong to InboxCleanupJob'
    assert NotifyEvent.exists?(kept_event.id)
    assert NotifyDelivery.exists?(fresh_webhook.id)
    assert NotifyEvent.exists?(fresh_event.id)
  end

  # ---- EventBus::InboxCleanupJob -----------------------------------------

  def test_inbox_cleanup_applies_the_read_and_unread_thresholds
    read_days = retention(:inbox_read_days)
    unread_days = retention(:inbox_unread_days)
    event = notify_event(created_at: Time.current)
    inbox = lambda do |delivered_at:, read: false, status: :delivered, created_at: Time.current|
      delivery(event, channel: 'database', status:, delivered_at:, inbox_read: read, created_at:)
    end

    read_old      = inbox.(delivered_at: (read_days + 1).days.ago, read: true)
    read_fresh    = inbox.(delivered_at: (read_days - 1).days.ago, read: true)
    unread_old    = inbox.(delivered_at: (unread_days + 1).days.ago)
    unread_kept   = inbox.(delivered_at: (read_days + 1).days.ago) # unread rows live longer
    skipped_old   = inbox.(delivered_at: nil, status: :skipped, created_at: (read_days + 1).days.ago)
    skipped_fresh = inbox.(delivered_at: nil, status: :skipped)
    email_old     = delivery(event, channel: 'email', status: :delivered, delivered_at: (unread_days + 1).days.ago,
                                    created_at: Time.current)

    EventBus::InboxCleanupJob.perform_now

    gone = [ read_old, unread_old, skipped_old ].map(&:id)
    kept = [ read_fresh, unread_kept, skipped_fresh, email_old ].map(&:id)
    assert_empty NotifyDelivery.where(id: gone).pluck(:id)
    assert_equal kept.sort, NotifyDelivery.where(id: kept).pluck(:id).sort
  end

  # ---- Git::TrashCleanupJob -----------------------------------------------

  def test_trash_cleanup_removes_only_expired_entries
    # The same default bin/test exports for the stack's gitaly
    storage_path = ENV.fetch('GITSKIFF_INTEGRATION_REPOS') { Rails.root.join('tmp/integration_repositories').to_s }
    days = retention(:git_trash_days)

    expired = File.join(storage_path, 'trash', "itest-deadbeef_#{(days + 1).days.ago.to_i}.del")
    fresh   = File.join(storage_path, 'trash', "itest-cafef00d_#{1.hour.ago.to_i}.del")
    junk    = File.join(storage_path, 'trash', 'itest-not-a-trash-entry')
    [ expired, fresh, junk ].each do |entry|
      FileUtils.mkdir_p(entry)
      File.write(File.join(entry, 'config'), '')
    end

    Git::TrashCleanupJob.perform_now

    assert_not File.directory?(expired), 'expired trash entry is removed'
    assert File.directory?(fresh), 'entry inside the retention window stays'
    assert File.directory?(junk), 'unparseable entry is left for an operator'
  ensure
    FileUtils.rm_rf([ expired, fresh, junk ].compact)
  end

  # ---- Git::PushReceiptCleanupJob -----------------------------------------

  # A receipt of no repository: the job only looks at status and age
  def push_receipt(status, created_at:)
    GitPushReceipt.create!(push_id: SecureRandom.uuid, gl_repository: "repo-itest-cleanup-#{SecureRandom.hex(4)}",
                           identifier: 'user-itest', raw_changes: '', status:, created_at:, processed_at: created_at)
  end

  def test_push_receipt_cleanup_drops_ended_receipts_with_their_tasks_past_retention
    old = (Git::PushReceiptCleanupJob::RETENTION + 1.day).ago
    fresh = (Git::PushReceiptCleanupJob::RETENTION - 1.day).ago
    ended = %w[processed discarded missing_pre_receive].map { |status| push_receipt(status, created_at: old) }
    ended.each { |record| record.tasks.create!(task_key: 'itest:1', payload: {}) }
    live = %w[pending prepared].map { |status| push_receipt(status, created_at: old) }
    kept = push_receipt('processed', created_at: fresh)

    Git::PushReceiptCleanupJob.perform_now

    assert_empty GitPushReceipt.where(id: ended.map(&:id))
    assert_empty GitPushTask.where(git_push_receipt_id: ended.map(&:id))
    assert_equal (live + [ kept ]).map(&:id).sort, GitPushReceipt.where(id: (live + [ kept ]).map(&:id)).pluck(:id).sort
  end

  # ---- Files jobs (MinIO) ------------------------------------------------

  def minio
    return @minio if @minio

    client = MinioClient.new
    skip 'MinIO unavailable' unless client.available?
    # The throwaway stack MinIO starts without the attachments bucket
    client.ensure_bucket(client.send(:default_bucket))
    @minio = client
  end

  # Uploads an object and inserts its AttachFile row directly: the model's
  # validations / callbacks (quota, operate log) are not what these jobs test.
  def stored_attach_file(created_at: Time.current, attachable: nil, user: alice)
    upload = minio.upload(nil, body: 'itest cleanup', file_name: "itest-cleanup-#{SecureRandom.hex(4)}.txt")
    assert upload, 'MinIO upload failed'
    remote = "#{minio.send(:default_bucket)}/#{upload[:id]}"
    row = { name: 'itest-cleanup.txt', remote_file_name: remote, user_id: user.id, size: 13,
            created_at:, updated_at: created_at }
    row.merge!(attachable_type: attachable.class.name, attachable_id: attachable.id) if attachable
    AttachFile.find(AttachFile.insert(row, returning: :id).rows.first.first)
  end

  def test_clean_orphans_drops_unattached_files_older_than_a_day
    ticket = IntegrationTests::Fixtures.ticket(title: 'itest cleanup attachable')
    orphan_old   = stored_attach_file(created_at: 2.days.ago)
    orphan_fresh = stored_attach_file(created_at: 1.hour.ago)
    attached_old = stored_attach_file(created_at: 2.days.ago, attachable: ticket)

    Files::CleanOrphansJob.perform_now

    assert_not AttachFile.exists?(orphan_old.id)
    assert_not minio.object_exists?(orphan_old.remote_file_name)
    [ orphan_fresh, attached_old ].each do |af|
      assert AttachFile.exists?(af.id)
      assert minio.object_exists?(af.remote_file_name)
    end
  end

  def test_cleanup_uploads_destroys_the_staged_files_of_a_session
    user = IntegrationTests::Fixtures.create_user('itest-cleanup')
    staged = stored_attach_file(user:)
    foreign = stored_attach_file(user: alice) # same ids set, another user's file
    kept = stored_attach_file(user:)
    session = [ user.id, 'Repo', 0 ]
    key = Files::CleanupUploadsJob.redis_key(*session)
    Sidekiq.redis { |r| r.sadd(key, [ staged.id, foreign.id ].map(&:to_s)) }

    Files::CleanupUploadsJob.perform_now(*session)

    assert_not AttachFile.exists?(staged.id)
    assert_not minio.object_exists?(staged.remote_file_name)
    assert AttachFile.exists?(foreign.id), 'only files of the session user are destroyed'
    assert AttachFile.exists?(kept.id), 'files never staged are untouched'
    assert_equal 0, Sidekiq.redis { |r| r.exists(key) }
  ensure
    Sidekiq.redis { |r| r.del(key) } if key
  end

  def test_cleanup_uploads_deregistered_files_survive
    user = IntegrationTests::Fixtures.create_user('itest-cleanup')
    committed = stored_attach_file(user:)
    session = [ user.id, 'Repo', 0 ]
    Sidekiq.redis { |r| r.sadd(Files::CleanupUploadsJob.redis_key(*session), committed.id.to_s) }
    Files::CleanupUploadsJob.deregister(*session, [ committed.id ])

    Files::CleanupUploadsJob.perform_now(*session)

    assert AttachFile.exists?(committed.id)
  end

  def test_destroy_attachments_removes_rows_and_objects
    files = [ stored_attach_file, stored_attach_file ]

    Files::DestroyAttachmentsJob.perform_now(files.map(&:id), files.map(&:remote_file_name) + [ '' ])

    assert_empty AttachFile.where(id: files.map(&:id))
    files.each { |af| assert_not minio.object_exists?(af.remote_file_name) }
  end
end
