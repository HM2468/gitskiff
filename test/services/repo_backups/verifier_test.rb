# frozen_string_literal: true

require 'test_helper'

# RepoBackups::Verifier against stand-ins for the Gitaly client and the
# repository lock: which repositories the drill samples and what it records.
class RepoBackups::VerifierTest < ActiveSupport::TestCase
  CHECKSUM = 'a' * 40

  class FakeClient
    attr_reader :requests
    attr_accessor :checksum, :restore_result

    def initialize
      @requests = []
      @checksum = CHECKSUM
      @restore_result = Object.new
    end

    def restore_backup(vanity:, always_create:)
      @requests << [ :restore, vanity.relative_path, always_create ]
      restore_result
    end

    def calculate_checksum
      @requests << [ :checksum ]
      checksum
    end

    def remove = @requests << [ :remove ]
  end

  setup do
    setup_release_test_context
    @now = Time.current.change(usec: 0)
    @repos = [ @repo ] + 2.times.map do |i|
      Repo.create!(name: "verifier-#{i}-#{SecureRandom.hex(4)}", path: "verifier-#{i}-#{SecureRandom.hex(4)}",
                   namespace_id: @user.namespace.id, creator_id: @user.id, visibility: 'public')
    end
    # The sample spans the whole table, which lanes running beside this one
    # write to: the drill here sees the case's repositories only, and leaves
    # the others' rows alone
    active = RepoBackup.method(:active)
    repo_ids = @repos.map(&:id)
    stub_singleton_method(RepoBackup, :active) { active.call.where(repo_id: repo_ids) }
    @clients = Hash.new { |clients, repository| clients[repository] = FakeClient.new }
    clients = @clients
    stub_singleton_method(Gitaly::Client::RepositoryService, :new) { |repository| clients[repository] }
    lock = Object.new
    lock.define_singleton_method(:renew!) { true }
    stub_singleton_method(RepoBackups::Lock, :with) { |_repo_id, &block| block.call(lock); true }
    @published = []
    published = @published
    stub_singleton_method(EventBus, :publish) { |key, **options| published << [ key, options[:metadata] ] }
  end

  teardown do
    restore_singleton_method(RepoBackup, :active)
    restore_singleton_method(EventBus, :publish)
    restore_singleton_method(RepoBackups::Lock, :with)
    restore_singleton_method(Gitaly::Client::RepositoryService, :new)
    RepoBackup.where(repo_id: @repos.map(&:id)).delete_all
    Repo.where(id: @repos.map(&:id) - [ @repo.id ]).delete_all
    teardown_release_test_context
  end

  def backed_up(repo, changed_at:, latest_at:, verified_at: nil)
    RepoBackup.create!(repo:, disk_path: repo.disk_path, base_backup_id: 'b', latest_at:, base_created_at: latest_at,
                       backed_up_checksum: CHECKSUM, last_status: 'ok', changed_at:, verified_at:)
  end

  def verify(sample_size) = RepoBackups::Verifier.new(sample_size:, now: @now).call

  test 'the sample leaves out repositories written to since their backup, so they cannot starve the drill' do
    pushed = backed_up(@repos[0], changed_at: @now - 1.hour, latest_at: @now - 2.hours)
    quiet = [ @repos[1], @repos[2] ].map { |repo| backed_up(repo, changed_at: @now - 3.hours, latest_at: @now - 2.hours) }

    results = verify(2)

    assert_equal quiet.map(&:repo_id).sort, results.keys.sort
    assert_equal [ true, true ], results.values
    assert_nil pushed.reload.verified_at

    # Back in the sample once its next backup is taken
    pushed.update!(latest_at: @now - 30.minutes)
    assert_equal({ @repos[0].id => true }, verify(1))
  end

  test 'a mismatching checksum fails the drill and notifies the super admins' do
    backed_up(@repos[0], changed_at: @now - 3.hours, latest_at: @now - 2.hours)
    @clients.default_proc = ->(clients, repository) { clients[repository] = FakeClient.new.tap { |c| c.checksum = 'b' * 40 } }

    assert_equal({ @repos[0].id => false }, verify(1))
    assert_equal [ [ 'system.repo_backup_verify_failed', { 'repo' => @repos[0].path_with_namespace, 'content' => nil } ] ],
                 @published
  end

  # The scratch repository does not exist before the restore: without
  # always_create a missing backup is reported as skipped instead of counting
  # as restored
  test 'a repository without a backup in the storage fails the drill and says so' do
    backup = backed_up(@repos[0], changed_at: @now - 3.hours, latest_at: @now - 2.hours)
    @clients.default_proc = ->(clients, repository) { clients[repository] = FakeClient.new.tap { |c| c.restore_result = :skipped } }

    assert_equal({ @repos[0].id => false }, verify(1))
    assert_equal false, backup.reload.verified_ok
    assert_equal [ [ 'system.repo_backup_verify_failed',
                     { 'repo' => @repos[0].path_with_namespace, 'content' => 'no backup in the backup storage' } ] ], @published
    assert_equal false, @clients.values.first.requests.first.last
  end
end
