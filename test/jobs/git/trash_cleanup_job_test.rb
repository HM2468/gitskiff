# frozen_string_literal: true

require 'test_helper'

# Git::TrashCleanupJob's backup purge: the RepoBackup rows of repositories
# deleted past the trash retention, whether or not they ever had a backup.
class Git::TrashCleanupJobTest < ActiveSupport::TestCase
  setup do
    setup_release_test_context
    @deleted = []
    stub_singleton_method(GitalyClient::RepositoryService, :new, ->(*) { service })
    stub_singleton_method(RepoBackups::Lock, :with) { |_repo_id, &block| block.call(lock); true }
    # The trash sweep itself is not what this test is about
    stub_singleton_method(GitalyClient, :call, ->(*) { [] })
  end

  teardown do
    restore_singleton_method(GitalyClient, :call)
    restore_singleton_method(RepoBackups::Lock, :with)
    restore_singleton_method(GitalyClient::RepositoryService, :new)
    RepoBackup.where(repo_id: @repo.id).delete_all
    teardown_release_test_context
  end

  def service
    Object.new.tap { |fake| fake.define_singleton_method(:delete_all_backups) { @deleted << true } }
  end

  def lock = Object.new.tap { |fake| fake.define_singleton_method(:renew!) { true } }

  def row(**attributes)
    RepoBackup.create!(repo_id: @repo.id, disk_path: @repo.disk_path, changed_at: 1.week.ago, **attributes)
  end

  test 'a repository that was never backed up is forgotten without asking gitaly' do
    row(repo_deleted_at: 2.days.ago)
    stub_singleton_method(GitalyClient::RepositoryService, :new, ->(*) { raise 'a repository without backups has nothing to delete' })

    assert_nothing_raised { Git::TrashCleanupJob.perform_now }

    assert_empty RepoBackup.where(repo_id: @repo.id)
    assert_empty @deleted
  end

  test 'a repository with backups has them deleted before its row goes' do
    row(repo_deleted_at: 2.days.ago, backup_storage: 'default', base_backup_id: 'b', latest_at: 1.week.ago)

    Git::TrashCleanupJob.perform_now

    assert_equal [ true ], @deleted
    assert_empty RepoBackup.where(repo_id: @repo.id)
  end

  test 'a repository deleted within the retention keeps its backups and its row' do
    row(repo_deleted_at: 1.hour.ago, backup_storage: 'default', base_backup_id: 'b', latest_at: 1.week.ago)

    Git::TrashCleanupJob.perform_now

    assert_empty @deleted
    assert_equal 1, RepoBackup.where(repo_id: @repo.id).count
  end
end
