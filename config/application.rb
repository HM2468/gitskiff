require File.expand_path('../boot', __FILE__)
require File.expand_path('../../lib/gitskiff/string', __FILE__)
require 'rails/all'

# Compatibility shim: re-implements the old DescriptorPool#build DSL removed
# in google-protobuf 4.x, required by the vendored gitaly _pb.rb files.
require_relative 'protobuf_compat'

# Add lib/ to $LOAD_PATH so initializers can reference lib constants before
# Zeitwerk autoloading completes (Rails 8 no longer adds lib/ to $LOAD_PATH).
$LOAD_PATH.unshift File.expand_path('../../lib', __FILE__)

# ActiveRecord patches; ignored by Zeitwerk, so required explicitly
require 'gitskiff/active_model'
# Middleware classes referenced by config/initializers/request_context.rb,
# which runs before lib/ can be autoloaded
require 'gitskiff/middleware/request_store'
require 'gitskiff/middleware/request_context'
# Read by config/initializers/3_sidekiq.rb, for the same reason
require 'gitskiff/cron_time_zone'

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Gitskiff
  class Application < Rails::Application
    config.eager_load_paths.push(*%W[#{config.root}/lib
                                   #{config.root}/app/controllers/concerns
                                   #{config.root}/app/models/concerns
                                   #{config.root}/app/git])

    initializer 'gitskiff.autoloader', before: :setup_main_autoloader do
      # lib/gitskiff/string.rb assigns Gitskiff::String = ::String (not a class/module
      # definition) and lib/gitskiff/active_model.rb only patches ActiveRecord, so
      # Zeitwerk cannot autoload them. Both are required explicitly above.
      Rails.autoloaders.main.ignore(Rails.root.join('lib/gitskiff/string.rb'))
      Rails.autoloaders.main.ignore(Rails.root.join('lib/gitskiff/active_model.rb'))
      # Required above: an initializer must not autoload a reloadable constant
      Rails.autoloaders.main.ignore(Rails.root.join('lib/gitskiff/cron_time_zone.rb'))

      # Teach Zeitwerk the acronyms and directory-to-constant mappings.
      # ip.rb => IP, gitskiff_html.rb => GitskiffHTML (lib/rouge/formatters, code
      # views), infra/ dir => Service namespace.
      Rails.autoloaders.main.inflector.inflect(
        'ip'            => 'IP',
        'gitskiff_html' => 'GitskiffHTML',
        'infra'         => 'Service',
        'ding_talk'     => 'DingTalk',
        'wechat_work'   => 'WechatWork'
      )
    end

    config.active_job.queue_adapter = :sidekiq

    # Configure Active Record encryption from environment variables.
    if ENV['ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY'].present?
      config.active_record.encryption.primary_key         = ENV['ACTIVE_RECORD_ENCRYPTION_PRIMARY_KEY']
      config.active_record.encryption.deterministic_key   = ENV['ACTIVE_RECORD_ENCRYPTION_DETERMINISTIC_KEY']
      config.active_record.encryption.key_derivation_salt = ENV['ACTIVE_RECORD_ENCRYPTION_KEY_DERIVATION_SALT']
    end

    config.i18n.default_locale = :en
    config.i18n.available_locales = [ :en, :"zh-CN" ]
    config.i18n.enforce_available_locales = true
    # The server works in UTC end to end (storage, Gitaly dates, Time.zone);
    # pages convert to the viewer's browser time zone (local_time_tag).
    config.time_zone = 'UTC'

    # Configure the default encoding used in templates for Ruby 1.9.
    config.encoding = 'utf-8'

    # Configure sensitive parameters which will be filtered from the log file.
    config.filter_parameters += [ :password, :password_confirm, :token, :private_token, :access_token,
                                 :user_sync_code, :password_sync_code, :cookie, :authenticated_url,
                                 :api_token_secret, :webhook_secret, :credentials_ref, :job_params,
                                 :configuration_json ]

    # Enable escaping HTML in JSON.
    config.active_support.escape_html_entities_in_json = true

    # Use SQL instead of Active Record's schema dumper when creating the database.
    # This is necessary if your schema can't be completely dumped by the schema dumper,
    # like if you have constraints or database-specific column types
    # config.active_record.schema_format = :sql

    config.to_prepare do
      Devise::SessionsController.layout 'devise'
      Devise::RegistrationsController.layout 'devise'
      Devise::ConfirmationsController.layout 'devise'
      Devise::UnlocksController.layout 'devise'
      Devise::PasswordsController.layout 'devise'
      Devise::Mailer.layout 'mailer'
    end

    # Cross-origin access is only needed by browser-based OAuth / MCP clients;
    # the web UI is same-origin
    config.middleware.insert_before 0, Rack::Cors do
      allow do
        origins '*'
        resource '/oauth/token', credentials: false, headers: :any, methods: %i[post options]
        # OAuth discovery / registration / revocation
        %w[/.well-known/oauth-* /oauth/register /oauth/revoke].each do |path|
          resource path, credentials: false, headers: :any, methods: %i[get post options]
        end
      end
    end

    config.middleware.insert 0, Rack::UTF8Sanitizer
    config.middleware.delete Rack::ETag
    config.middleware.delete Rack::ConditionalGet
    # Escaped exceptions (outside development): ErrorsController renders 4xx;
    # 5xx answer with the bare status for the gateway's static pages
    config.exceptions_app = ->(env) { ErrorsController.action(:show).call(env) }
    config.paths['config/routes.rb'] = [ 'config/routes.rb' ]

    config.action_dispatch.default_headers = {
      'X-XSS-Protection' => '1; mode=block',
      'X-Content-Type-Options' => 'nosniff',
      'X-UA-Compatible' => 'chrome=1'
    }

    config.active_record.yaml_column_permitted_classes = [ Symbol ]
    config.active_record.use_yaml_unsafe_load = true
  end
end

# Single source of truth for app configuration: loads config/settings.yml and
# derives the external-URL family (host / protocol / port / hosts) from the
# GITSKIFF_HOST + GITSKIFF_PROTOCOL ENV pair. Required after the class body
# above (engine paths and Rails.application are ready, dotenv has already
# loaded .env via the before_configuration hook) and before
# config/environments/*.rb, so environment files derive their host wiring
# (config.hosts, ActionCable origins, mailer URL options) from Settings
# instead of hardcoding hostnames.
require_relative 'settings'
