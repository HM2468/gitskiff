# frozen_string_literal: true

# Test environment for every test run — unit and integration suites alike.
#
# The integration stack is started by Procfile.test (bin/integration-test):
# internal-API stub (127.0.0.1:9999), integration gitaly (127.0.0.1:9998,
# storage tmp/integration_repositories) and a throwaway minio
# (127.0.0.1:9100, MINIO_ENDPOINT override on the test process). Its test
# process runs with RAILS_ENV=test, so THIS file configures the Rails side
# of that stack:
#
#   * gitaly: the `test:` storages entry in config/settings.yml points at
#     tcp://127.0.0.1:<GITALY_INTEGRATION_PORT> (default 9998) — the same
#     address / storage the Procfile.test gitaly is rendered with.
#   * redis_cratos (below): git gc lock handle, mirrors development.rb.
#   * ActionMailer :test delivery: integration cases assert on
#     ActionMailer::Base.deliveries instead of a real SMTP round-trip.
#
# When the test process exits, foreman kills every stack process.
Gitskiff::Application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # The test environment is used exclusively to run your application's
  # test suite. You never need to work with it otherwise.
  config.cache_classes = true
  config.eager_load = false
  config.cache_store = :memory_store

  # Configure public file server for tests with Cache-Control for performance.
  config.public_file_server.enabled = true
  config.public_file_server.headers = { 'Cache-Control' => 'public, max-age=3600' }

  # Show full error reports and disable caching.
  config.consider_all_requests_local = true
  config.action_controller.perform_caching = false

  # CSRF protection off so integration tests can POST directly.
  config.action_controller.allow_forgery_protection = false

  # Raise exceptions instead of rendering exception templates.
  config.action_dispatch.show_exceptions = false

  # Disable request forgery protection in test environment.
  config.active_support.deprecation = :stderr

  # Store uploaded files on the local file system in a temporary directory.
  config.active_storage.service = :test if config.respond_to?(:active_storage)

  # Tell Action Mailer not to deliver emails to the real world. Deliveries
  # MUST be performed (into ActionMailer::Base.deliveries — that is what
  # :test means): the integration mail cases read that array, and disabling
  # them makes every deliver_now a silent no-op.
  config.action_mailer.delivery_method = :test
  config.action_mailer.perform_deliveries = true

  # Dedicated Redis handle for git gc locks / rime state (see RepoGitGc,
  # GitApi::AccessService#rime_info) — mirrors development.rb; without it
  # every Repo#git_gc_locked? call raises in the test environment.
  config.redis_cratos = Redis.new(url: ENV.fetch('REDIS_URL', 'redis://localhost:6379'))
end
