# frozen_string_literal: true

# Shared setup/teardown helpers for tests that exercise release-related code.
# Include this module in any test class that creates Repo/Release records and
# needs to suppress Gitaly/Redis/external-service callbacks.
module ReleaseTestHelpers
  # Skips callbacks that require Redis / Gitaly / full request context, then
  # creates a @user and @repo for use in tests.
  def setup_release_test_context
    Repo.skip_callback(:commit, :after, :on_repo_commit)
    Release.skip_callback(:commit, :after, :expire_latest_release_key)

    @user = User.create!(
      username:              "test_user_#{SecureRandom.hex(4)}",
      email:                 "test_#{SecureRandom.hex(4)}@example.com",
      password:              'password123',
      password_confirmation: 'password123',
      name:                  'Test User'
    )

    ns = @user.namespace
    @repo = Repo.create!(
      name:         "test-repo-#{SecureRandom.hex(4)}",
      path:         "test-repo-#{SecureRandom.hex(4)}",
      namespace_id: ns.id,
      creator_id:   @user.id,
      visibility:   Repo::PUBLIC
    )
  end

  # Restores callbacks and deletes all records created by setup_release_test_context.
  def teardown_release_test_context
    Repo.set_callback(:commit, :after, :on_repo_commit)
    Release.set_callback(:commit, :after, :expire_latest_release_key)

    if @repo
      AttachFile.where(repo_id: @repo.id).each(&:delete)
      Release.where(repo_id: @repo.id).each(&:delete)
      @repo.delete
    end
    @user&.delete
  end

  def stub_event_class
    Event.define_singleton_method(:create_ref_event)      { |*_| nil }
    Event.define_singleton_method(:update_ref_event_data) { |*_| nil }
  end

  def stub_notification_worker
    NotificationWorker.define_singleton_method(:perform_async) { |*_| nil }
  end

  # Removes a singleton method added during a test, ignoring NameError if it
  # was never added (e.g. the test was skipped or never reached that stub).
  def restore_singleton_method(klass, method_name)
    klass.singleton_class.remove_method(method_name)
  rescue NameError
    nil
  end
end
