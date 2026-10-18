# frozen_string_literal: true

# Integration test: creates a real Release and runs Release::ArchiveJob inline,
# verifying that zip + tar.gz archives are uploaded to the MinIO gitskiff-code
# bucket. The repo and its commit/tag are built just-in-time through the real
# services against the integration gitaly (IntegrationTests::Fixtures), so no
# dev-database data is borrowed; run it via bin/integration-test.
#
#   bin/integration-test test/integration/release_archive_minio_test.rb

require 'test_helper'

class ReleaseArchiveMinioTest < ActiveSupport::TestCase
  setup do
    skip 'MinIO unavailable' unless MinioClient.new.available?
    skip 'integration gitaly is not running — start the test stack with bin/integration-test' unless gitaly_reachable?

    stub_event_class
  end

  teardown do
    restore_singleton_method(Event, :create_ref_event)
    restore_singleton_method(Event, :update_ref_event_data)
  end

  test 'Release::ArchiveJob uploads zip and tar.gz to MinIO gitskiff-code bucket' do
    team = IntegrationTests::Fixtures.e2e_team
    user = IntegrationTests::Fixtures.e2e_owner
    repo = IntegrationTests::Fixtures.create_repo(team, path: 'release-archive',
                                                        files: { 'docs/readme.md' => "archive me\n" })
    commit_id = repo.repository.commit(repo.default_branch).id
    tag_version = "v-integ-#{SecureRandom.hex(4)}"

    release = IntegrationTests::Fixtures.release(repo, tag_version:, user:)
    assert release.persisted?

    # Run the job inline — no Sidekiq needed
    Release::ArchiveJob.new.perform(release.id)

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
    end
  end

  private

  def gitaly_reachable?
    require 'socket'
    TCPSocket.new('127.0.0.1', ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i).close
    true
  rescue Errno::ECONNREFUSED, Errno::EADDRNOTAVAIL
    false
  end
end
