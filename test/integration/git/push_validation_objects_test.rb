# frozen_string_literal: true

require 'test_helper'
require 'open3'
require 'tmpdir'
require 'socket'

# Real Git objects and RPCs, without the HTTP/SSH gateways. All repositories
# live under the isolated integration storage, never the demo storage.
class PushValidationObjectsTest < ActiveSupport::TestCase
  Subject = Struct.new(:storages, :disk_path, :gl_repository, :path_with_namespace,
                       :single_file_limit, :fetch_push_config_without_create)

  setup do
    begin
      TCPSocket.new('127.0.0.1', ENV.fetch('GITALY_INTEGRATION_PORT', '9998').to_i).close
    rescue Errno::ECONNREFUSED
      skip 'integration gitaly is not running — start the test stack with bin/test'
    end
    Gitskiff::SafeRequestStore.begin!
    root = Settings.gitskiff.repos_path
    @dir = Dir.mktmpdir('push-objects-', root)
    @bare = File.join(@dir, 'repo.git')
    git('init', '--bare', @bare)
    @incoming = File.join(@bare, 'objects', 'incoming-test')
    FileUtils.mkdir_p(@incoming)
    @quarantine = { 'GIT_OBJECT_DIRECTORY' => @incoming,
                    'GIT_ALTERNATE_OBJECT_DIRECTORIES' => File.join(@bare, 'objects') }
    @config = RepoPushConfig.new
    @config.define_singleton_method(:allow_invoke?) { |*| true }
    @subject = Subject.new('gitaly-1', "#{File.basename(@dir)}/repo", 'repo-123', 'alice/objects', 1, @config)
    @user = Struct.new(:commit_emails).new([ 'alice@example.com' ])
    GitObject::HookEnv.set(@subject.gl_repository, {
      'GIT_OBJECT_DIRECTORY_RELATIVE' => 'objects/incoming-test',
      'GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE' => [ 'objects' ]
    })
  end

  teardown do
    Gitskiff::SafeRequestStore.end!
    Gitskiff::SafeRequestStore.clear!
  end

  def git(*args, env: {}, input: '', raw: false)
    environment = { 'GIT_CONFIG_GLOBAL' => File::NULL, 'GIT_CONFIG_NOSYSTEM' => '1',
                    'GIT_AUTHOR_NAME' => 'Alice', 'GIT_COMMITTER_NAME' => 'Alice',
                    'GIT_AUTHOR_EMAIL' => 'alice@example.com', 'GIT_COMMITTER_EMAIL' => 'alice@example.com' }.merge(env)
    command = [ 'git' ]
    command += [ '--git-dir', @bare ] if @bare && File.directory?(@bare)
    output, error, status = Open3.capture3(environment, *command, *args, stdin_data: input, binmode: true)
    assert status.success?, error
    raw ? output : output.strip
  end

  def validate!(oid)
    GitApi::PushValidationService.new(@subject, @user, [ oid ]).validate!
  end

  test 'ancestry RPC distinguishes diverged history from missing objects' do
    tree = git('mktree')
    parent = git('commit-tree', tree, '-m', 'parent')
    child = git('commit-tree', tree, '-p', parent, '-m', 'child')
    other = git('commit-tree', tree, '-m', 'independent root')
    GitObject::HookEnv.set(@subject.gl_repository, {})
    repository = GitObject::Repository.new(@subject.storages, @subject.disk_path, @subject.gl_repository)
    client = Gitaly::Client::CommitService.new(repository)
    assert client.ancestor?(parent, child)
    assert_not client.ancestor?(other, child)
    assert_raises(GRPC::Internal) { client.ancestor?('f' * 40, child) }
    assert_raises(GRPC::Internal) { client.ancestor?(parent, 'f' * 40) }
  end

  # Original git-hook review diagnostic #1, now enforced by Rails /allowed.
  test 'rejects an 8 MiB highly compressible loose blob against a 1 MiB limit' do
    oid = git('hash-object', '-w', '--stdin', env: @quarantine, input: 'a' * 8.megabytes)
    loose = File.join(@incoming, oid[0, 2], oid[2..])
    assert File.size(loose) < 1.megabyte
    assert_raises(GitApi::PushValidationService::Rejected) { validate!(oid) }
  end

  # Original diagnostic #2: a pack's small compressed size is not a quota.
  test 'rejects an 8 MiB highly compressible packed blob against a 1 MiB limit' do
    oid = git('hash-object', '-w', '--stdin', env: @quarantine, input: 'a' * 8.megabytes)
    loose = File.join(@incoming, oid[0, 2], oid[2..])
    pack = git('pack-objects', '--stdout', env: @quarantine, input: "#{oid}\n", raw: true)
    assert pack.bytesize < 1.megabyte
    git('index-pack', '--stdin', env: @quarantine, input: pack)
    File.unlink(loose)
    assert_raises(GitApi::PushValidationService::Rejected) { validate!(oid) }
  end

  test 'allows more than 100 genuinely new commits and does not recheck existing history' do
    tree = git('mktree')
    existing = git('commit-tree', tree, '-m', 'old message', env: {
      'GIT_AUTHOR_EMAIL' => 'bob@example.com', 'GIT_COMMITTER_EMAIL' => 'bob@example.com' })
    git('update-ref', 'refs/heads/develop', existing)
    # A client may resend an object already present in the main object database.
    git('hash-object', '-t', 'commit', '-w', '--stdin', env: @quarantine,
        input: git('cat-file', 'commit', existing, raw: true))
    tip = existing
    105.times { |i| tip = git('commit-tree', tree, '-p', tip, '-m', "valid: #{i}", env: @quarantine) }
    @config.assign_attributes(restrict_push_own_commit: true, restrict_commit_message: true, commit_message_regex: '\\Avalid:')
    validate!(tip)
    # New commits from another author must still be rejected.
    bad = git('commit-tree', tree, '-p', tip, '-m', 'valid: wrong author', env: @quarantine.merge(
      'GIT_AUTHOR_EMAIL' => 'bob@example.com', 'GIT_COMMITTER_EMAIL' => 'bob@example.com'))
    assert_raises(GitApi::PushValidationService::Rejected) { validate!(bad) }
  end

  # Original diagnostic #3: an unavailable object directory must fail closed.
  test 'missing quarantine fails instead of skipping object checks' do
    GitObject::HookEnv.set(@subject.gl_repository, {
      'GIT_OBJECT_DIRECTORY_RELATIVE' => 'objects/missing-quarantine',
      'GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE' => [ 'objects' ]
    })
    assert_raises(GRPC::BadStatus) { validate!('a' * 40) }
  end

  test 'ignores non-object files in the quarantine directory' do
    FileUtils.mkdir_p(File.join(@incoming, 'info'))
    File.binwrite(File.join(@incoming, 'info', 'metadata'), 'x' * 2.megabytes)
    tree = git('mktree', env: @quarantine)
    oid = git('commit-tree', tree, '-m', 'valid: with metadata', env: @quarantine)
    validate!(oid)
    assert File.size(File.join(@incoming, 'info', 'metadata')) > 1.megabyte
  end

  # Original diagnostic #5: validate the tagged commit, not the tag message.
  test 'annotated tag is accepted when the tagged commit matches the message rule' do
    tree = git('mktree', env: @quarantine)
    oid = git('commit-tree', tree, '-m', 'valid: tagged', env: @quarantine)
    tag = git('mktag', env: @quarantine, input: "object #{oid}\ntype commit\ntag v1\ntagger Alice <alice@example.com> 1700000000 +0000\n\nRelease\n")
    @config.assign_attributes(restrict_commit_message: true, commit_message_regex: '\\Avalid:')
    validate!(tag)
  end

  test 'checks the full commit message rather than the display truncation' do
    tree = git('mktree', env: @quarantine)
    message = "subject\n\n#{'x' * 1.1.megabytes.to_i}\ntail-marker\n"
    oid = git('commit-tree', tree, '-F', '-', env: @quarantine, input: message)
    @config.assign_attributes(restrict_commit_message: true, commit_message_regex: 'tail-marker\\z')
    validate!(oid)
    @config.commit_message_regex = 'message is too big\\z'
    assert_raises(GitApi::PushValidationService::Rejected) { validate!(oid) }
  end
end
