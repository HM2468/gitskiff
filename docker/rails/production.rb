# config/environments/production.rb (docker overlay)
Gitskiff::Application.configure do
  # Rails 8: use enable_reloading instead of deprecated cache_classes
  config.enable_reloading = false
  config.eager_load = true

  config.consider_all_requests_local       = false
  config.action_controller.perform_caching = true

  # ActionCable rejects cross-origin sockets; comma-separated full origins
  config.action_cable.allowed_request_origins =
    ENV.fetch('CABLE_ALLOWED_ORIGINS') { Settings.gitskiff.url }.split(',').map(&:strip)

  config.cache_store = :redis_cache_store, {
    url: ENV.fetch('REDIS_URL', 'redis://redis:6379/0'),
    expires_in: 15.days
  }

  # Dedicated Redis handle for the git gc lock and the rime state (RepoGitGc,
  # GitApi::AccessService#rime_info). Required: push authorization
  # (RepoGitGc#git_gc_locked?) raises without it, as development.rb and
  # test.rb say of their own.
  config.redis_cratos = Redis.new(url: ENV.fetch('REDIS_URL', 'redis://redis:6379/0'))

  # Puma serves static files; nginx handles /assets/ directly via named volume
  config.public_file_server.enabled = true
  config.public_file_server.headers = { 'Cache-Control' => 'public, max-age=31536000, immutable' }

  config.action_mailer.raise_delivery_errors = true
  config.action_mailer.perform_deliveries    = true
  # SMTP settings come from settings.yml `mailer.smtp` (config/initializers/action_mailer.rb)
  config.action_mailer.delivery_method       = :smtp
  # Links in mails: same host / protocol as the external base URL (config/settings.rb)
  mailer_url_options = { host: Settings.gitskiff.host, protocol: Settings.gitskiff.protocol }
  mailer_url_options[:port] = Settings.gitskiff.port if Settings.gitskiff.non_standard_port
  config.action_mailer.default_url_options = mailer_url_options

  config.log_level = :info
  config.logger    = ActiveSupport::TaggedLogging.new(Logger.new($stdout))
  config.log_tags  = [ :request_id ]
end
