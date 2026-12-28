# frozen_string_literal: true

# Shared setup/teardown helpers for tests that exercise release-related code.
# Include this module in any test class that creates Repo/Release records and
# needs to suppress Gitaly/Redis/external-service callbacks.
module ReleaseTestHelpers
  # Skips callbacks that require Redis / Gitaly / full request context, then
  # creates a @user and @repo for use in tests.
  def setup_release_test_context
    Repo.skip_callback(:commit, :after, :on_repo_commit)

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
      visibility:   'public'
    )
  end

  # Restores callbacks and deletes all records created by setup_release_test_context.
  def teardown_release_test_context
    Repo.set_callback(:commit, :after, :on_repo_commit)

    if @repo
      AttachFile.where(repo_id: @repo.id).each(&:delete)
      Release.where(repo_id: @repo.id).each(&:delete)
      @repo.delete
    end
    @user&.delete
  end

  # Stubs Event's push-event writers with a snapshot of the originals.
  # Event's methods are defined in its own singleton class (`class << self`
  # in app/models/event.rb), so a plain define/remove cycle would DELETE the
  # original for the rest of the process and break every later test that
  # pushes a branch or tag — use stub_singleton_method for those.
  def stub_event_class
    stub_singleton_method(Event, :create_ref_event)      { |*| nil }
    stub_singleton_method(Event, :update_ref_event_data) { |*| nil }
  end

  # define_singleton_method + a backup of the original, so
  # restore_singleton_method can put the real implementation back no matter
  # where it was defined. The body runs with klass as its self — a block of
  # define_singleton_method is a method body — so the test's instance
  # variables and methods are not reachable in it: capture what it needs in a
  # local first (`fake = FakeClient.new; stub_singleton_method(X, :new) { fake }`)
  # and give it a splat or the right arity for the call's arguments.
  def stub_singleton_method(klass, method_name, &body)
    backup = backup_name(method_name)
    singleton = klass.singleton_class
    singleton.alias_method(backup, method_name) unless singleton.method_defined?(backup) || singleton.private_method_defined?(backup)
    klass.define_singleton_method(method_name, &body)
  end

  # Removes a singleton stub added during a test, ignoring NameError if it
  # was never added (e.g. the test was skipped or never reached that stub).
  # With a snapshot (stub_singleton_method) the original is restored; without
  # one (a bare define_singleton_method) the stub is removed and the
  # original from the ancestor chain shows through again.
  def restore_singleton_method(klass, method_name)
    backup = backup_name(method_name)
    singleton = klass.singleton_class
    if singleton.method_defined?(backup) || singleton.private_method_defined?(backup)
      singleton.alias_method(method_name, backup)
      singleton.remove_method(backup)
    else
      singleton.remove_method(method_name)
    end
  rescue NameError
    nil
  end

  # Stands in for the queue at a job's boundary: job_class.perform_later(*args)
  # is recorded instead of handed to a queue adapter, so nothing is queued, let
  # alone run asynchronously, and no adapter is swapped. Returns the array the
  # calls land in — the arguments of each, in order — for the case to assert on
  # what the code under test queued. The stand-in answers an accepted push as
  # ActiveJob does, a job whose successfully_enqueued? is true, which callers
  # reading the enqueue back rely on (GitPushReceipt#enqueue!);
  # restore_singleton_method(job_class, :perform_later) in the teardown puts
  # the real method back. One capture per job class at a time: a second one
  # over the first records into its own array only until it is restored, and
  # the real method is back from then on. A job the code hands over as
  # job_class.set(...).perform_later never reaches the class method —
  # capture_configured_enqueues takes those.
  def capture_enqueues(job_class)
    handed = []
    stub_singleton_method(job_class, :perform_later) do |*args|
      handed << args
      EnqueuedJob.new(args)
    end
    handed
  end

  # The accepted push capture_enqueues answers with
  EnqueuedJob = Struct.new(:args) do
    def successfully_enqueued? = true
  end

  # capture_enqueues for a job the code hands over as
  # job_class.set(...).perform_later (Files::CleanupUploadsJob's
  # set(wait: TTL), Users::DestroyJob, Cicd::DispatchJob,
  # EventBus::InboxBroadcastJob): ActiveJob::ConfiguredJob#perform_later
  # builds the job and enqueues it itself, so the call never reaches the
  # class method perform_later. job_class.set answers a stand-in whose
  # perform_later records the arguments the same way, and the scheduling
  # code around it (register's Redis bookkeeping) runs for real;
  # restore_singleton_method(job_class, :set) in the teardown puts the real
  # method back.
  def capture_configured_enqueues(job_class)
    handed = []
    stub_singleton_method(job_class, :set) { |*| Configured.new(handed) }
    handed
  end

  # The configured job capture_configured_enqueues answers job_class.set with
  Configured = Struct.new(:handed) do
    def perform_later(*args)
      handed << args
      EnqueuedJob.new(args)
    end
  end

  private

  def backup_name(method_name)
    :"__test_stubbed_#{method_name}"
  end
end
