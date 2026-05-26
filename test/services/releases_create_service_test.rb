# frozen_string_literal: true

require 'test_helper'

class Releases::CreateServiceTest < ActiveSupport::TestCase
  # ---------------------------------------------------------------------------
  # Setup / teardown
  # ---------------------------------------------------------------------------

  def setup
    # Suppress callbacks that need Redis / Gitaly / full request context.
    Repo.skip_callback(:commit, :after, :on_repo_commit)

    # Release has two after_commit blocks; skip the ones that hit external services.
    # The anonymous block (NotificationWorker + expire_release_count_cache) stays
    # because expire_release_count_cache only touches Rails.cache — harmless in test.
    # We only suppress the named one that hits Redis cache key lookup.
    Release.skip_callback(:commit, :after, :expire_latest_release_key)

    # push_ticket_changeset_v1 is registered as after_commit on AttachFile but has
    # no implementation. Patch the method onto the class so the callback doesn't
    # raise NoMethodError when attach files are created/updated.
    AttachFile.define_method(:push_ticket_changeset_v1) { nil } unless AttachFile.method_defined?(:push_ticket_changeset_v1)

    @user = User.create!(
      username:              "svc_user_#{SecureRandom.hex(4)}",
      email:                 "svc_#{SecureRandom.hex(4)}@example.com",
      password:              'password123',
      password_confirmation: 'password123',
      name:                  'Service User'
    )

    ns = @user.namespace
    @repo = Repo.create!(
      name:         "test-repo-#{SecureRandom.hex(4)}",
      path:         "test-repo-#{SecureRandom.hex(4)}",
      namespace_id: ns.id,
      creator_id:   @user.id,
      visibility:   Repo::PUBLIC
    )

    stub_gitaly
    stub_event_class
    stub_workers
    stub_minio_available
  end

  def teardown
    Repo.set_callback(:commit, :after, :on_repo_commit)
    Release.set_callback(:commit, :after, :expire_latest_release_key)

    restore_singleton_method(Event,               :create_ref_event)
    restore_singleton_method(Event,               :update_ref_event_data)
    restore_singleton_method(NotificationWorker,  :perform_async)
    restore_singleton_method(ReleaseArchiveWorker, :perform_async)
    restore_singleton_method(MinioClient,          :new)

    AttachFile.where(repo_id: @repo.id).each(&:delete)
    Release.where(repo_id: @repo.id).each(&:delete)
    @repo&.delete
    @user&.delete
  end

  # ---------------------------------------------------------------------------
  # Stub helpers
  # ---------------------------------------------------------------------------

  def stub_gitaly
    fake_commit = OpenStruct.new(id: 'a1b2c3d4e5f6' * 3)
    fake_tag    = OpenStruct.new(commit: fake_commit, name: 'v-stub')

    @repo.repository.define_singleton_method(:find_tag)     { |_| nil }
    @repo.repository.define_singleton_method(:add_tag)      { |*_| fake_tag }
    @repo.repository.define_singleton_method(:branch_names) { [] }
    @repo.repository.define_singleton_method(:tag_names)    { [] }
  end

  def stub_event_class
    Event.define_singleton_method(:create_ref_event)    { |*_| nil }
    Event.define_singleton_method(:update_ref_event_data) { |*_| nil }
  end

  def stub_workers
    NotificationWorker.define_singleton_method(:perform_async)   { |*_| nil }
    ReleaseArchiveWorker.define_singleton_method(:perform_async)  { |*_| nil }
  end

  def stub_minio_available
    stub = build_minio_stub(available: true)
    MinioClient.define_singleton_method(:new) { stub }
  end

  def stub_minio_unavailable
    stub = build_minio_stub(available: false)
    MinioClient.define_singleton_method(:new) { stub }
  end

  def build_minio_stub(available:)
    m = Object.new
    m.define_singleton_method(:available?) { available }
    m.define_singleton_method(:upload) do |*_|
      { url: 'http://minio/bucket/key',
        group_name: 'gitskiff-attach',
        file_blob_id: SecureRandom.hex(8),
        extension: 'txt' }
    end
    m.define_singleton_method(:delete)        { |*_| true }
    m.define_singleton_method(:presigned_url) { |*_| 'http://minio/presigned' }
    m
  end

  # Removes a singleton method added during a test, ignoring NameError if it
  # was never added (e.g. the test was skipped or never reached that stub).
  def restore_singleton_method(klass, method_name)
    klass.singleton_class.remove_method(method_name)
  rescue NameError
    nil
  end

  # ---------------------------------------------------------------------------
  # Factory helper
  # ---------------------------------------------------------------------------

  def default_params(overrides = {})
    release_overrides = overrides.delete(:release) { {} }
    {
      release: {
        title:        'v1 Release',
        description:  'Initial release',
        tag_version:  "v1.0.#{SecureRandom.hex(2)}",
        ref:          'a1b2c3d4e5f6' * 3,
        release_type: 'normal'
      }.merge(release_overrides)
    }.merge(overrides)
  end

  def create_service(params = default_params)
    Releases::CreateService.new(@repo, @user, params)
  end

  # Builds an AttachFile owned by @user with no attachable (pre-upload state).
  # attachable_type: 'Release' is required to pass repo_or_team_limit validation
  # on repos that are not in a team and have no category tags.
  def orphan_attach_file(name: "file-#{SecureRandom.hex(4)}.pdf")
    AttachFile.create!(
      name:             name,
      ext:              File.extname(name),
      size:             1024,
      remote_file_name: "gitskiff-attach/#{SecureRandom.hex(8)}/#{name}",
      url:              "http://minio/gitskiff-attach/#{name}",
      repo_id:          @repo.id,
      team_id:          @repo.team_id,
      user_id:          @user.id,
      group_name:       'gitskiff-attach',
      attachable_type:  'Release'
    )
  end

  # ---------------------------------------------------------------------------
  # Happy path — no attached files
  # ---------------------------------------------------------------------------

  test 'returns :success for valid params' do
    assert_equal :success, create_service.execute[:status]
  end

  test 'persists release to database' do
    result = create_service.execute
    assert Release.exists?(result[:release].id)
  end

  test 'creates release with correct attributes' do
    params = default_params(release: { title: 'My Release', description: 'Desc', tag_version: 'v2.0.0' })
    result = Releases::CreateService.new(@repo, @user, params).execute

    release = result[:release]
    assert_equal 'My Release', release.title
    assert_equal 'Desc',       release.description
    assert_equal 'v2.0.0',     release.tag_version
    assert_equal @user.id,     release.author_id
    assert_equal @repo.id,     release.repo_id
  end

  test 'result includes tag key' do
    result = create_service.execute
    assert_not_nil result[:tag]
  end

  # ---------------------------------------------------------------------------
  # AttachFile linking
  # ---------------------------------------------------------------------------

  test 'links pre-uploaded files to the new release' do
    af1 = orphan_attach_file(name: 'notes.pdf')
    af2 = orphan_attach_file(name: 'binary.zip')

    result = create_service(default_params(attach_id_array: [af1.id, af2.id])).execute
    assert_equal :success, result[:status]

    release_id = result[:release].id
    [af1, af2].each do |af|
      af.reload
      assert_equal release_id, af.attachable_id,   "#{af.name}: attachable_id should point to the new release"
      assert_equal 'Release',  af.attachable_type,  "#{af.name}: attachable_type should be 'Release'"
    end
  end

  test 'does not link files owned by another user' do
    other = User.create!(
      username: "other_#{SecureRandom.hex(4)}", email: "o_#{SecureRandom.hex(4)}@x.com",
      password: 'password123', password_confirmation: 'password123', name: 'Other'
    )
    af = AttachFile.create!(
      name: 'other.pdf', ext: '.pdf', size: 512,
      remote_file_name: 'gitskiff-attach/xx/other.pdf',
      url: 'http://minio/other.pdf',
      repo_id: @repo.id, team_id: @repo.team_id,
      user_id: other.id, group_name: 'gitskiff-attach',
      attachable_type: 'Release'
    )

    result = create_service(default_params(attach_id_array: [af.id])).execute
    assert_equal :success, result[:status]
    assert_nil af.reload.attachable_id
  ensure
    af&.delete
    other&.delete
  end

  test 'returns error when two attached files share the same name' do
    af1 = orphan_attach_file(name: 'dup.pdf')
    af2 = orphan_attach_file(name: 'dup.pdf')

    result = create_service(default_params(attach_id_array: [af1.id, af2.id])).execute

    assert_equal :error, result[:status]
    assert_match /same name/i, result[:message]
  end

  test 'destroys pre-uploaded files when release creation fails' do
    af = orphan_attach_file

    # Stub Release#save! (called internally by create!) to raise on the relation.
    # We patch the instance method so the AR relation path is also intercepted.
    Release.define_method(:save!) { |*_| raise ActiveRecord::RecordInvalid.new(self) }
    result = create_service(default_params(attach_id_array: [af.id])).execute

    assert_equal :error, result[:status]
    assert_not AttachFile.exists?(af.id), 'orphan file should be cleaned up on failure'
  ensure
    Release.remove_method(:save!) rescue nil
  end

  # ---------------------------------------------------------------------------
  # ReleaseArchiveWorker (MinIO upload trigger)
  # ---------------------------------------------------------------------------

  test 'enqueues ReleaseArchiveWorker with correct release id when MinIO is available' do
    enqueued_id = nil
    ReleaseArchiveWorker.define_singleton_method(:perform_async) { |id| enqueued_id = id }

    result = create_service.execute

    assert_equal result[:release].id, enqueued_id
  end

  test 'does not enqueue ReleaseArchiveWorker when MinIO is unavailable' do
    enqueued = false
    ReleaseArchiveWorker.define_singleton_method(:perform_async) { |*_| enqueued = true }
    stub_minio_unavailable

    create_service.execute

    assert_not enqueued
  end

  # ---------------------------------------------------------------------------
  # Input validation / error cases
  # ---------------------------------------------------------------------------

  test 'returns error when release key is absent from params' do
    result = Releases::CreateService.new(@repo, @user, {}).execute
    assert_equal :error, result[:status]
  end

  test 'returns error when tag_version is already used by another release' do
    tag = "v1.0.#{SecureRandom.hex(2)}"
    Release.create!(
      title: 'Existing', description: 'Desc', tag_version: tag,
      ref: 'a1b2c3d4e5f6' * 3, author_id: @user.id, repo_id: @repo.id
    )

    result = create_service(default_params(release: { tag_version: tag })).execute

    assert_equal :error, result[:status]
    assert_match /already exists/i, result[:message]
  end
end
