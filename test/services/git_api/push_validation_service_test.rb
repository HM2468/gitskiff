# frozen_string_literal: true

require 'test_helper'

class GitApi::PushValidationServiceTest < ActiveSupport::TestCase
  Subject = Struct.new(:id, :storages, :disk_path, :gl_repository, :path_with_namespace,
                       :single_file_limit, :fetch_push_config_without_create)
  UserEmails = Struct.new(:commit_emails)

  setup do
    Gitskiff::SafeRequestStore.begin!
    @config = RepoPushConfig.new
    @config.define_singleton_method(:allow_invoke?) { |*| true }
    @subject = Subject.new(123, 'gitaly-1', 'validation-test', 'repo-123', 'alice/test', 1, @config)
    @user = UserEmails.new([ 'alice@example.com' ])
    @calls = []
    @existing = []
    @blobs = []
    @commits = []
    @lfs_pointers = []
    test = self
    stub_singleton_method(Gitaly::Client, :call) do |_storage, _service, rpc, request, **options|
      test.rpc(rpc, request, options)
    end
  end

  teardown do
    restore_singleton_method(Gitaly::Client, :call)
    Gitskiff::SafeRequestStore.end!
    Gitskiff::SafeRequestStore.clear!
  end

  def rpc(rpc, request, options)
    @calls << [ rpc, request, options ]
    raise @rpc_error if @rpc_error
    raise @rpc_errors[rpc] if @rpc_errors&.key?(rpc)

    case rpc
    when :list_all_blobs, :list_blobs
      [ Struct.new(:blobs).new(@blobs) ].each
    when :list_all_lfs_pointers, :list_lfs_pointers
      [ Struct.new(:lfs_pointers).new(@lfs_pointers) ].each
    when :list_all_commits, :list_commits
      [ Struct.new(:commits).new(@commits) ].each
    when :check_objects_exist
      header, query = request.to_a
      @existence_repository = header.repository
      assert_empty header.revisions
      revisions = query.revisions.map do |oid|
        Gitaly::CheckObjectsExistResponse::RevisionExistence.new(name: oid, exists: @existing.include?(oid))
      end
      revisions = [] if @incomplete_existence
      [ Gitaly::CheckObjectsExistResponse.new(revisions:) ].each
    else
      flunk "Unexpected RPC #{rpc}"
    end
  end

  def quarantine!
    GitObject::HookEnv.set(@subject.gl_repository, {
      'GIT_OBJECT_DIRECTORY_RELATIVE' => 'objects/incoming-test',
      'GIT_ALTERNATE_OBJECT_DIRECTORIES_RELATIVE' => [ 'objects' ]
    })
  end

  def validate!(revisions = [ 'a' * 40 ])
    GitApi::PushValidationService.new(@subject, @user, revisions).validate!
  end

  def blob(oid = 'b' * 40, size = 8.megabytes)
    Gitaly::ListAllBlobsResponse::Blob.new(oid:, size:)
  end

  def commit(oid, email: 'alice@example.com', message: 'valid: commit')
    Gitaly::GitCommit.new(id: oid, subject: message, body: message, body_size: message.bytesize,
      author: Gitaly::CommitAuthor.new(email:), committer: Gitaly::CommitAuthor.new(email:))
  end

  test 'checks decompressed blob size in quarantine using metadata only' do
    quarantine!
    @blobs = [ blob ]
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    request = @calls.find { |rpc, *| rpc == :list_all_blobs }[1]
    assert_equal 'objects/incoming-test', request.repository.git_object_directory
    assert_empty request.repository.git_alternate_object_directories
    assert_equal 0, request.bytes_limit
    assert_equal 0, request.limit
    assert_equal '', @existence_repository.git_object_directory
    assert_empty @existence_repository.git_alternate_object_directories
  end

  test 'ignores existing oversized blobs and existing commits even when resent in quarantine' do
    quarantine!
    @blobs = [ blob ]
    @config.restrict_push_own_commit = true
    @commits = [ commit('c' * 40, email: 'bob@example.com') ]
    @existing = [ 'b' * 40, 'c' * 40 ]
    validate!
    assert @calls.any? { |rpc, *| rpc == :check_objects_exist }
  end

  test 'checks blobs beyond the former 2000 object limit without quarantine' do
    @blobs = Array.new(2001) { |i| blob(i.to_s(16).rjust(40, '0'), 1) } + [ blob ]
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    request = @calls.first[1]
    assert_equal 0, request.limit
    assert_equal [ 'a' * 40, '--not', '--all' ], request.revisions.to_a
  end

  test 'checks every new commit without rejecting a history exceeding 100 commits' do
    quarantine!
    @config.restrict_commit_message = true
    @config.commit_message_regex = '\\Avalid:'
    @commits = Array.new(210) { |i| commit(i.to_s(16).rjust(40, '0')) }
    validate!
    @commits[-1] = commit('d' * 40, message: 'invalid')
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
  end

  test 'enforces suffix and ownership rules' do
    %i[restrict_author_email_suffix restrict_push_own_commit].each do |rule|
      @config.assign_attributes(restrict_author_email_suffix: false, restrict_push_own_commit: false)
      @config.public_send("#{rule}=", true)
      @config.author_email_suffix = '@example.com'
      @commits = [ commit('c' * 40, email: 'bob@other.com') ]
      assert_raises(GitApi::PushValidationService::Rejected) { validate! }
      @commits = [ commit('c' * 40) ]
      validate!
    end
  end

  test 'registered author rule accepts any registered user and rejects unknown authors' do
    @config.require_registered_author = true
    looked_up = []
    stub_singleton_method(User, :find_by_commit_email) do |email|
      looked_up << email
      Object.new if email == 'bob@example.com'
    end

    @commits = [ commit('c' * 40, email: 'Bob@example.com'), commit('d' * 40, email: 'bob@example.com') ]
    validate!
    assert_equal [ 'bob@example.com' ], looked_up, 'one lookup per author email, case-insensitive'

    @commits = [ commit('e' * 40, email: 'ghost@example.com') ]
    error = assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    assert_match 'does not belong to a registered user', error.message
  ensure
    restore_singleton_method(User, :find_by_commit_email)
  end

  def lfs_pointer(oid, id: 'd' * 40)
    data = "version https://git-lfs.github.com/spec/v1\noid sha256:#{oid}\nsize 12\n"
    Gitaly::LFSPointer.new(oid: id, size: data.bytesize, data:)
  end

  def stub_lfsd(missing: [], error: nil)
    asked = @asked = []
    stub_singleton_method(Lfsd::Client, :new) do
      client = Object.new
      client.define_singleton_method(:missing_objects) do |repo_id, oids, **|
        raise error if error

        asked << [ repo_id, oids ]
        oids & missing
      end
      client
    end
  end

  test 'rejects new LFS pointers whose objects were not uploaded' do
    present, absent = 'a' * 64, 'b' * 64
    @lfs_pointers = [ lfs_pointer(present), lfs_pointer(absent, id: 'e' * 40) ]
    stub_lfsd(missing: [ absent ])

    error = assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    assert_match absent, error.message
    assert_no_match present, error.message
    assert_equal [ [ 123, [ present, absent ] ] ], @asked
    assert_equal [ 'a' * 40, '--not', '--all' ], @calls.last[1].revisions.to_a

    stub_lfsd
    validate!
  ensure
    restore_singleton_method(Lfsd::Client, :new)
  end

  test 'scans the quarantine for pointers and skips objects the repository already has' do
    quarantine!
    @subject.single_file_limit = 0
    @lfs_pointers = [ lfs_pointer('b' * 64) ]
    @existing = [ 'd' * 40 ]
    stub_lfsd(missing: [ 'b' * 64 ])

    validate!
    assert_empty @asked
    request = @calls.find { |rpc, *| rpc == :list_all_lfs_pointers }[1]
    assert_empty request.repository.git_alternate_object_directories
  ensure
    restore_singleton_method(Lfsd::Client, :new)
  end

  test 'an unreachable lfsd never passes a push with pointers' do
    @lfs_pointers = [ lfs_pointer('b' * 64) ]
    stub_lfsd(error: Lfsd::LfsServerUnavailable.new('down'))

    assert_raises(Lfsd::LfsServerUnavailable) { validate! }
  ensure
    restore_singleton_method(Lfsd::Client, :new)
  end

  test 'uses the stricter size limit and preserves fractional MB' do
    @subject.single_file_limit = 0.5
    @blobs = [ blob('b' * 40, 0.5.megabytes.to_i) ]
    validate!
    @blobs << blob('c' * 40, 0.5.megabytes.to_i + 1)
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    @subject.single_file_limit = 0
    @config.restrict_file_size = true
    @config.max_file_size = 1
    @blobs = [ blob ]
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
  end

  test 'zero means unlimited and deletions introduce no objects' do
    @subject.single_file_limit = 0
    validate!
    assert_equal [ :list_lfs_pointers ], @calls.map(&:first), 'only the LFS check, no size check'
    @calls.clear
    @subject.single_file_limit = 1
    validate!([])
    assert_empty @calls
  end

  test 'RPC failure and incomplete existence replies never pass validation' do
    @rpc_error = GRPC::Unavailable.new('unavailable')
    assert_raises(GRPC::Unavailable) { validate! }
    @rpc_error = nil
    quarantine!
    @blobs = [ blob ]
    @incomplete_existence = true
    assert_raises(IOError) { validate! }
  end

  test 'commit enumeration failure propagates after blob checks succeed' do
    @config.restrict_commit_message = true
    @config.commit_message_regex = '\\Avalid:'
    failure = GRPC::Unavailable.new('commit stream interrupted')
    @rpc_errors = { list_commits: failure }
    error = assert_raises(GRPC::Unavailable) { validate! }
    assert_same failure, error
    assert_equal [ :list_blobs, :list_commits ], @calls.map(&:first)
  end

  test 'invalid limits are configuration errors while zero and fractions retain their defined meaning' do
    [ nil, -1, Float::NAN, Float::INFINITY, 'invalid' ].each do |limit|
      @subject.single_file_limit = limit
      assert_raises(GitApi::PushValidationService::Rejected) { validate! }
    end
    @subject.single_file_limit = 0
    validate!
    @subject.single_file_limit = 0.5
    @blobs = [ blob('b' * 40, 0.5.megabytes.to_i + 1) ]
    assert_raises(GitApi::PushValidationService::Rejected) { validate! }
  end

  test 'exhausting the total budget rejects instead of checking a partial history' do
    validator = GitApi::PushValidationService.new(@subject, @user, [ 'a' * 40 ])
    validator.instance_variable_set(:@deadline, 0)
    assert_raises(GitApi::PushValidationService::DeadlineExceeded) { validator.validate! }
  end
end
