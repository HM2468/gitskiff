# frozen_string_literal: true

# Integration test: creates a real Release and runs ReleaseArchiveWorker inline,
# verifying that zip + tar.gz archives are uploaded to MinIO gitskiff-code bucket.
#
# Borrows Gitaly data from dev repo 656 (hm303/hm303-repo-01) by hard-wiring its
# disk_path and storages onto a fresh test-DB Repo record. Gitaly routes by
# (storages, disk_path), so the test repo transparently reuses the real git data.
#
# Run:
#   bin/rails test test/integration/release_archive_minio_test.rb

require 'test_helper'

class ReleaseArchiveMinioTest < ActiveSupport::TestCase
  # Taken from dev repo 656 — update if that repo is rebuilt.
  GITALY_STORAGES  = '127.0.0.1'
  GITALY_DISK_PATH = 'repos/d6/2a/d62a7b3da232bd0ac1f7520a3b5bb57b171aec57f960f55b47b1987d4e398f68'
  REAL_COMMIT_ID   = 'f3ea6c715125a1da91d2e844c4a570a1186e1d45'

  def setup
    skip 'MinIO unavailable' unless MinioClient.new.available?

    setup_release_test_context
    stub_event_class
    stub_notification_worker

    # Override disk_path + storages so Gitaly resolves to the real git repo on disk.
    # This bypasses the hashed-path after_create without triggering callbacks.
    @repo.update_columns(storages: GITALY_STORAGES, disk_path: GITALY_DISK_PATH)
    @repo.clear_repository_cache if @repo.respond_to?(:clear_repository_cache)
    @repo.instance_variable_set(:@repository, nil)
  end

  def teardown
    restore_singleton_method(Event,               :create_ref_event)
    restore_singleton_method(Event,               :update_ref_event_data)
    restore_singleton_method(NotificationWorker,  :perform_async)
    @user&.namespace&.delete
    teardown_release_test_context
  end

  test 'ReleaseArchiveWorker uploads zip and tar.gz to MinIO gitskiff-code bucket' do
    tag_version = "v-integ-#{SecureRandom.hex(4)}"
    commit_id   = REAL_COMMIT_ID

    @repo.repository.define_singleton_method(:find_tag) { |_| nil }
    @repo.repository.define_singleton_method(:add_tag) do |*_|
      OpenStruct.new(commit: OpenStruct.new(id: commit_id), name: tag_version)
    end

    params = {
      release: {
        title:        'Integration Test Release',
        description:  'Created by release_archive_minio_test',
        tag_version:  tag_version,
        ref:          commit_id,
        release_type: 'normal'
      }
    }

    result = Releases::CreateService.new(@repo, @user, params).execute
    assert_equal :success, result[:status], "CreateService failed: #{result[:message]}"

    release = result[:release]
    assert release.persisted?

    # Run the worker inline — no Sidekiq needed
    ReleaseArchiveWorker.new.perform(release.id)

    release.reload
    bucket = Gitskiff.config.minio.buckets['code']
    client = MinioClient.new

    %i[zip_attach_file_id tar_gz_attach_file_id].each do |field|
      af_id = release.send(field)
      assert af_id.present?, "#{field} should be set after worker runs"

      af = AttachFile.find(af_id)
      assert af.persisted?,                               "AttachFile #{af_id} should exist in DB"
      assert af.remote_file_name.start_with?(bucket),    "remote_file_name should start with #{bucket}, got: #{af.remote_file_name}"
      assert client.object_exists?(af.remote_file_name), "object #{af.remote_file_name} should exist in MinIO"

      puts "  [OK] #{field}: #{af.remote_file_name} (#{af.size} bytes)"
    end
  end
end
