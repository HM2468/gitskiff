# frozen_string_literal: true

require 'test_helper'
require 'socket'

# Repository backups from Rails through the integration gitaly, which
# Procfile.test runs with a file sink ([backup] in tmp/integration_gitaly.toml):
# the push mark a repository created with a README gets, the backup cycle of
# Git::BackupRepositoryJob against gitaly (full backup, increment, prune,
# delete all) and the restore drill of RepoBackups::Verifier.
class RepoBackupIntegrationTest < ActiveSupport::TestCase
  include CratosRedisTestHelper

  setup do
    begin
      TCPSocket.new('127.0.0.1', ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i).close
    rescue Errno::ECONNREFUSED
      skip 'integration Gitaly is not running'
    end
    require_cratos_redis!
    # Web writes leave receipts only while the in-process Rails app answers
    # the hooks' callbacks; what they hand to Git::PostReceiveJob is recorded
    # in place of a queue and drain_push_events runs the receipts by hand
    IntegrationTests::RailsServer.ensure_running!
    setup_release_test_context
    capture_enqueues(Git::PostReceiveJob)
    @repos = []
    # Sunday 2026-12-27 and the Monday after, 02:00 UTC
    @sunday = ActiveSupport::TimeZone['UTC'].local(2026, 12, 27, 2)
    @monday = @sunday + 1.day
    @schedule = RepoBackups::Schedule.new(RepoBackups::Schedule::Config.new(
      time_zone: 'UTC', window_start_hour: 1, window_end_hour: 6, full_backup_wday: 0, max_chain_days: 7))
  end

  teardown do
    restore_singleton_method(Git::PostReceiveJob, :perform_later)
    RepoBackup.where(repo_id: @repos.map(&:id)).delete_all if @user
    Repo.where(id: @repos.map(&:id)).delete_all if @user
    teardown_release_test_context if @user
  end

  # A repository of the case's user, created through the service like a user
  # would: with a README, a first commit the hooks report
  def create_repo(readme: true, files: {})
    IntegrationTests::Fixtures.create_repo(@user, path: "itest-backup-#{SecureRandom.hex(4)}", files:, readme:, user: @user).tap do |repo|
      @repos << repo
    end
  end

  def commit_file(repo, path, content)
    IntegrationTests::Fixtures.commit(repo, branch: repo.default_branch, user: @user,
                                       files: [ { method: 'add', path:, content: } ], message: "itest: add #{path}")
  end

  # What Sidekiq does with the writes of the repository so far: the push
  # event of every receipt (Git::PostReceiveJob) and the listener jobs it
  # queued — Git::MarkRepoChangedJob among them, run through Git::PushTaskJob
  def drain_push_events(repo)
    GitPushReceipt.where(gl_repository: repo.gl_repository).find_each do |receipt|
      Git::PostReceiveJob.perform_now(receipt.id)
      receipt.tasks.where("payload->>'job_class' = ?", 'Git::MarkRepoChangedJob').find_each do |task|
        Git::PushTaskJob.perform_now(task.id)
      end
    end
  end

  def backup_row(repo) = RepoBackup.find_by!(repo_id: repo.id)

  # Git::BackupRepositoryJob by hand (the gitaly:backup way: no slot, no
  # window). The backup ID is the second the step starts in, so a step waits
  # for the next second boundary and every step gets its own ID — on the
  # real clock. Never travel_to around real work in the git lane: the
  # in-process Rails app that answers every lane's hook callbacks runs in
  # this process, and a frozen clock makes it reject their timestamps
  # (InternalSignature: "Timestamp out of range").
  def backup_step(repo, mode)
    second = Time.current.to_i
    sleep(0.05) while Time.current.to_i == second
    Git::BackupRepositoryJob.perform_now(repo.id, mode, nil, false)
    row = backup_row(repo)
    if row.last_status == 'failed' && row.last_error&.include?('not configured')
      skip 'the integration gitaly runs without a backup sink (the [backup] section Procfile.test renders)'
    end
    row
  end

  # Restores step backup_id of repo into a scratch repository, which is
  # removed again: the response, :skipped when the step is gone from the sink
  def restore_step(repo, backup_id)
    scratch = GitObject::Repository.new(repo.storages, "@backup-verify/#{SecureRandom.hex(8)}")
    client = Gitaly::Client::RepositoryService.new(scratch)
    client.restore_backup(vanity: repo.repository.raw_repository.gitaly_repository, backup_id:, always_create: false)
  rescue GRPC::BadStatus => e
    raise unless e.message.include?('not configured')

    skip 'the integration gitaly runs without a backup sink (the [backup] section Procfile.test renders)'
  ensure
    begin
      client&.remove
    rescue GRPC::BadStatus
      nil
    end
  end

  # RepoBackups::Verifier's drill on this backup alone — the sample of the
  # real drill spans the whole database
  def drill(repo, backup)
    lock = RepoBackups::Lock.new(repo.id)
    assert lock.acquire
    RepoBackups::Verifier.new(sample_size: 1).send(:verify, backup, lock)
  ensure
    lock&.release
  end

  test 'a repository created with a README is marked by its push event and offered for its first backup' do
    repo = create_repo
    assert GitPushReceipt.where(gl_repository: repo.gl_repository).exists?, 'the initial commit went through the hooks'

    drain_push_events(repo)

    backup = RepoBackup.find_by(repo_id: repo.id)
    assert backup, 'the push event marked the repository'
    assert backup.changed_at
    assert_equal repo.disk_path, backup.disk_path
    assert RepoBackups::Planner.new(@schedule, now: @monday).due.where(repo_id: repo.id).exists?
    assert_equal :full, @schedule.step_for(backup, storage: repo.storages, at: @monday)
  end

  test 'an empty repository gets no push event, no mark, and is not offered' do
    repo = create_repo(readme: false)
    assert_empty GitPushReceipt.where(gl_repository: repo.gl_repository)

    drain_push_events(repo)

    assert_nil RepoBackup.find_by(repo_id: repo.id)
    refute RepoBackups::Planner.new(@schedule, now: @sunday).due.where(repo_id: repo.id).exists?
  end

  test 'a commit made on the web marks the repository again, for an increment' do
    repo = create_repo
    drain_push_events(repo)
    # The backup taken after the initial commit
    backed_up_at = Time.current
    RepoBackup.where(repo_id: repo.id).update_all(base_backup_id: 'b', base_created_at: backed_up_at, latest_at: backed_up_at,
                                                  backup_storage: repo.storages, last_status: 'ok')
    refute RepoBackups::Planner.new(@schedule, now: @monday).due.where(repo_id: repo.id).exists?, 'nothing changed since the backup'

    commit_file(repo, 'docs.md', "# Docs\n")
    drain_push_events(repo)

    backup = backup_row(repo)
    assert_operator backup.changed_at, :>, backup.latest_at
    assert RepoBackups::Planner.new(@schedule, now: @monday).due.where(repo_id: repo.id).exists?
    assert_equal :incremental, @schedule.step_for(backup, storage: repo.storages, at: @monday)
  end

  test 'a full backup and an increment are taken through gitaly, and the increment restores with the recorded checksum' do
    repo = create_repo
    drain_push_events(repo)

    full = backup_step(repo, 'auto')
    assert_equal 'ok', full.last_status, full.last_error
    assert_equal full.base_backup_id, full.latest_backup_id
    assert_equal 1, full.steps
    assert_equal repo.storages, full.backup_storage
    assert_equal repo.disk_path, full.disk_path
    assert_match(/\A[0-9a-f]{40}\z/, full.backed_up_checksum)

    commit_file(repo, 'more.md', "more\n")
    drain_push_events(repo)
    increment = backup_step(repo, 'incremental')
    assert_equal 'ok', increment.last_status, increment.last_error
    assert_equal full.base_backup_id, increment.base_backup_id
    assert_equal 2, increment.steps
    refute_equal full.latest_backup_id, increment.latest_backup_id

    assert_equal true, drill(repo, increment), 'the restore drill failed (see the storage log)'
    assert increment.reload.verified_ok
  end

  test 'a second full backup replaces the chain, and deleting every backup leaves nothing to restore' do
    repo = create_repo
    drain_push_events(repo)
    full = backup_step(repo, 'full')
    assert_equal 'ok', full.last_status, full.last_error
    commit_file(repo, 'more.md', "more\n")
    drain_push_events(repo)
    increment = backup_step(repo, 'incremental')
    assert_equal 'ok', increment.last_status, increment.last_error

    second = backup_step(repo, 'full')
    assert_equal 'ok', second.last_status, second.last_error
    assert_equal second.latest_backup_id, second.base_backup_id
    assert_equal 1, second.steps
    assert second.last_pruned_at, 'the earlier chain was pruned after the new full backup'

    assert_equal :skipped, restore_step(repo, full.base_backup_id)
    assert_equal :skipped, restore_step(repo, increment.latest_backup_id)
    refute_equal :skipped, restore_step(repo, second.base_backup_id)

    Gitaly::Client::RepositoryService.new(repo.repository.raw_repository).delete_all_backups
    assert_equal :skipped, restore_step(repo, second.base_backup_id)
  end

  # RepoBackups::ManualRun as the admin panel starts it, its job run by hand
  def manual_run(repo, action)
    second = Time.current.to_i
    sleep(0.05) while Time.current.to_i == second
    handed = capture_enqueues(Git::ManualRepoBackupJob)
    assert RepoBackups::ManualRun.start(repo, action, user: @user)
    assert RepoBackups::Lock.held?(repo.id), 'the queued run holds the lock'
    Git::ManualRepoBackupJob.perform_now(*handed.sole)
    refute RepoBackups::Lock.held?(repo.id)
    RepoBackups::ManualRun.status(repo.id)
  ensure
    restore_singleton_method(Git::ManualRepoBackupJob, :perform_later)
  end

  test 'a manual backup and restore reset the branches to the backed up state' do
    repo = create_repo
    drain_push_events(repo)
    head = -> { repo.repository.raw_repository.find_branch(repo.default_branch).dereferenced_target.id }

    run = manual_run(repo, 'backup')
    skip 'the integration gitaly runs without a backup sink' if run.error&.include?('not configured')
    assert_equal 'done', run.state, run.error
    backed_up = head.call

    commit_file(repo, 'later.md', "later\n")
    refute_equal backed_up, head.call

    run = manual_run(repo, 'restore')
    assert_equal 'done', run.state, run.error
    assert_equal backed_up, head.call
    assert_equal backed_up, repo.branches.find_by!(name: repo.default_branch).commit_sha
  ensure
    Gitskiff::Application.config.redis_cratos.del(RepoBackups::ManualRun.key(repo.id)) if repo
  end
end
