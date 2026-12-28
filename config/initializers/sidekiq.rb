# frozen_string_literal: true

require 'sidekiq/web'
module Sidekiq
  class Web
    # Mounted Rack apps do not run ApplicationController#set_locale.
    # Use the same preference service and override stale Sidekiq selections.
    class UserLocale
      def initialize(app)
        @app = app
      end

      def call(env)
        user = env['warden']&.user
        locale = user ? Users::LocaleService.new(user.id).get : 'en'
        env['rack.session'][:locale] = locale if env['rack.session']
        @app.call(env.merge('HTTP_ACCEPT_LANGUAGE' => locale))
      end
    end

    use UserLocale

    private

    def build_sessions
      middlewares = self.middlewares

      # unless using?(::Rack::Protection) || ENV['RACK_ENV'] == 'test'
      #   middlewares.unshift [[::Rack::Protection, { use: :authenticity_token }], nil]
      # end

      s = sessions
      return unless s

      unless using? ::Rack::Session::Cookie
        unless secret = Web.session_secret
          require 'securerandom'
          secret = SecureRandom.hex(64)
        end

        options = { secret: }
        options = options.merge(s.to_hash) if s.respond_to? :to_hash

        middlewares.unshift [ [ ::Rack::Session::Cookie, options ], nil ]
      end
    end
  end
end

REDIS_URL = ENV.fetch('REDIS_URL', 'redis://localhost:6379')

Sidekiq.configure_server do |config|
  config.redis = { url: REDIS_URL }
end

Sidekiq.configure_client do |config|
  config.redis = { url: REDIS_URL }
end

schedule_file = Rails.root.join('config/sidekiq_cron.yml')
# A misspelled zone stops every process at boot, not just the scheduler
Gitskiff::CronTimeZone.name

Sidekiq.configure_server do |config|
  config.on(:startup) do
    if schedule_file.exist?
      Sidekiq::Cron::Job.load_from_hash(Gitskiff::CronTimeZone.apply(YAML.load_file(schedule_file)))
    end
  end
end

module Gitskiff
  module SidekiqMiddleware
    # Opens Gitskiff::SafeRequestStore for the duration of each job
    class RequestStore
      def call(_worker, _job, _queue)
        Gitskiff::SafeRequestStore.begin!
        Gitskiff::SafeRequestStore.clear!
        Gitskiff::SafeRequestStore[:sidekiq_job] = true
        yield
      ensure
        Gitskiff::SafeRequestStore.end!
        Gitskiff::SafeRequestStore.clear!
      end
    end
  end
end

Sidekiq.configure_server do |config|
  config.server_middleware { |chain| chain.add Gitskiff::SidekiqMiddleware::RequestStore }
end

if Rails.env.test?
  Sidekiq.testing!(:fake)
  Sidekiq::Testing.server_middleware.add(Gitskiff::SidekiqMiddleware::RequestStore)
end

# Symbol args are used throughout the codebase for action dispatch in workers.
# Workers' perform methods convert string args back to symbols as needed.
Sidekiq.strict_args!(false)
