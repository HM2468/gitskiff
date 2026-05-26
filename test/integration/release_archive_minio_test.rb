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

    Repo.skip_callback(:commit, :after, :on_repo_commit)
    Release.skip_callback(:commit, :after, :expire_latest_release_key)
    AttachFile.define_method(:push_ticket_changeset_v1) { nil } unless AttachFile.method_defined?(:push_ticket_changeset_v1)

    Event.define_singleton_method(:create_ref_event)      { |*_| nil }
    Event.define_singleton_method(:update_ref_event_data) { |*_| nil }
    NotificationWorker.define_singleton_method(:perform_async) { |*_| nil }

    @user = User.create!(
      username:              "integ_#{SecureRandom.hex(4)}",
      email:                 "integ_#{SecureRandom.hex(4)}@example.com",
      password:              'password123',
      password_confirmation: 'password123',
      name:                  'Integration User'
    )

    ns = @user.namespace
    @repo = Repo.create!(
      name:         "integ-repo-#{SecureRandom.hex(4)}",
      path:         "integ-repo-#{SecureRandom.hex(4)}",
      namespace_id: ns.id,
      creator_id:   @user.id,
      visibility:   Repo::PUBLIC
    )

    # Override disk_path + storages so Gitaly resolves to the real git repo on disk.
    # This bypasses the hashed-path after_create without triggering callbacks.
    @repo.update_columns(storages: GITALY_STORAGES, disk_path: GITALY_DISK_PATH)
    @repo.clear_repository_cache if @repo.respond_to?(:clear_repository_cache)
    @repo.instance_variable_set(:@repository, nil)
  end

  def teardown
    Repo.set_callback(:commit, :after, :on_repo_commit)
    Release.set_callback(:commit, :after, :expire_latest_release_key)

    [:create_ref_event, :update_ref_event_data].each do |m|
      Event.singleton_class.remove_method(m) rescue nil
    end
    NotificationWorker.singleton_class.remove_method(:perform_async) rescue nil

    if @repo
      AttachFile.where(repo_id: @repo.id).each(&:delete)
      Release.where(repo_id: @repo.id).each(&:delete)
      @repo.delete
    end
    @user&.namespace&.delete
    @user&.delete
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
