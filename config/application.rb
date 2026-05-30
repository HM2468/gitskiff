require File.expand_path('../boot', __FILE__)
require File.expand_path('../../lib/gitskiff/string', __FILE__)
require 'rails/all'
require 'uri'

# Compatibility shim: re-implements the old DescriptorPool#build DSL removed
# in google-protobuf 4.x, required by the vendored gitaly _pb.rb files.
require_relative 'protobuf_compat'

# Add lib/ to $LOAD_PATH so initializers can reference lib constants before
# Zeitwerk autoloading completes (Rails 8 no longer adds lib/ to $LOAD_PATH).
$LOAD_PATH.unshift File.expand_path('../../lib', __FILE__)

# Eagerly require the core lib modules that initializers depend on, since
# Zeitwerk autoloading hasn't run yet when initializers execute.
require 'gitskiff/null_request_store'
require 'gitskiff/safe_request_store'
require 'gitskiff/logger'
require 'gitskiff/app_logger'
require 'gitskiff/active_model'
require 'gitskiff/backtrace_cleaner'
require 'gitskiff/middleware/basic_health_check'
require 'gitskiff/middleware/request_context'
require 'gitskiff/middleware/minio_proxy'
require 'gitskiff/runtime'
require 'gitskiff/regex'

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)
require 'html/pipeline'

module Gitskiff
  class Application < Rails::Application
    config.eager_load_paths.push(*%W[#{config.root}/lib
                                   #{config.root}/app/finders
                                   #{config.root}/app/controllers/concerns
                                   #{config.root}/app/models/concerns
                                   #{config.root}/app/models/hooks
                                   #{config.root}/app/models/members
                                   #{config.root}/app/models/operate_logs
                                   #{config.root}/app/models/cache_keys])

    # not try to autoload it; it is required explicitly in config/routes.rb.
    initializer 'gitskiff.ignore_api_dir', before: :setup_main_autoloader do
      # lib/gitskiff/string.rb assigns Gitskiff::String = ::String (not a class/module
      # definition), so Zeitwerk cannot autoload it. It is already required
      # explicitly in application.rb, so just tell Zeitwerk to skip it.
      Rails.autoloaders.main.ignore(Rails.root.join('lib/gitskiff/string.rb'))

      # Teach Zeitwerk the acronyms used in lib/ so that, e.g., ip.rb maps to
      # class IP (not Ip), gitskiff_html.rb maps to GitskiffHTML (not GitskiffHtml).
      Rails.autoloaders.main.inflector.inflect(
        'ip'            => 'IP',
        'gitskiff_html' => 'GitskiffHTML'
      )

      # app/services/infra/ is a physical grouping directory, not a namespace.
      # Collapse it so that infra/base.rb defines Service::Base (not Infra::Base).
      # Same for infra/concerns/ which holds plain modules (Validatable, Pageable, etc.).
      Rails.autoloaders.main.collapse(Rails.root.join('app/services/infra'))
      Rails.autoloaders.main.collapse(Rails.root.join('app/services/infra/concerns'))
    end

    foss_eager_load_paths = config.eager_load_paths.dup.freeze
    load_paths = lambda do |dir:|
      ext_paths = foss_eager_load_paths.each_with_object([]) do |path, memo|
        ext_path = config.root.join(dir, Pathname.new(path).relative_path_from(config.root))
        memo << ext_path.to_s
      end

      config.eager_load_paths.push(*ext_paths)
      config.paths['lib/tasks'].unshift "#{config.root}/#{dir}/lib/tasks"
      config.paths['app/views'].unshift "#{config.root}/#{dir}/app/views"
    end

    config.i18n.default_locale = :en
    config.i18n.available_locales = [ :en, :"zh-CN" ]
    config.i18n.enforce_available_locales = true
    config.time_zone = 'Beijing'

    # Configure the default encoding used in templates for Ruby 1.9.
    config.encoding = 'utf-8'

    # Configure sensitive parameters which will be filtered from the log file.
    config.filter_parameters += [ :password, :password_confirm, :token, :private_token, :access_token,
                                 :user_sync_code, :password_sync_code, :cookie, :authenticated_url ]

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

    config.middleware.insert_before 0, Rack::Cors do
      allow do
        origins '*'
        resource '/oauth/token',
                 credentials: false,
                 headers: :any,
                 methods: :any
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/api/v5/*',
          credentials: true,
          headers: :any,
          methods: :any,
          expose: %w[Etag total_count total_page]
      end

      allow do
        origins '*'
        resource '/api/v5/*',
          credentials: false,
          headers: :any,
          methods: :any,
          expose: %w[Etag total_count total_page]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/teams/*',
                 credentials: true,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page Api-Version]
      end

      allow do
        origins '*'
        resource '/teams/*',
                 credentials: false,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page Api-Version]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/search/translate',
                 credentials: true,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/m/markdown_preview',
                 credentials: true,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/events/code_answer',
                 credentials: false,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page]
      end

      allow do
        origins '*'
        resource '/events/code_answer',
                 credentials: false,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/activities/*',
                 credentials: true,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page]
        resource '/activity/tenth_setting',
                 credentials: false,
                 headers: :any,
                 methods: :any,
                 expose: %w[Etag total_count total_page]
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/*',
                 credentials: false,
                 headers: :any,
                 methods: :any
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/api/v3/internal/my_resources',
                 headers: :any,
                 methods: :get
        resource '/notifications/notices',
                 headers: :any,
                 methods: :get
        resource '/notifications/unread_count',
                 headers: :any,
                 methods: :get
        resource '/tours',
                 headers: :any,
                 methods: :get
      end

      allow do
        origins Settings.gitskiff.hosts
        resource '/businesses',
          credentials: true,
          headers: :any,
          methods: :any
      end
    end


    config.middleware.insert 0, Rack::UTF8Sanitizer
    config.middleware.insert_before Rack::ETag, Gitskiff::Middleware::MinioProxy
    config.middleware.delete Rack::ETag
    config.middleware.delete Rack::ConditionalGet
    config.exceptions_app = self.routes
    config.paths['config/routes.rb'] = [ 'config/routes.rb' ]
    config.action_view.sanitized_allowed_attributes = %w[id class checked disabled type target]
    config.action_view.sanitized_allowed_tags = %w[table input tr td th s strike]

    config.action_dispatch.default_headers = {
      'X-XSS-Protection' => '1; mode=block',
      'X-Content-Type-Options' => 'nosniff',
      'X-UA-Compatible' => 'chrome=1'
    }

    config.active_record.yaml_column_permitted_classes = [ Symbol ]
    config.active_record.use_yaml_unsafe_load = true
  end
end
