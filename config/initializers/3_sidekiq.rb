# frozen_string_literal: true

require 'sidekiq/web'
module Sidekiq
  class Web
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

def redis_resque_url
  path = Rails.root.join('config', 'resque.yml')
  YAML.load(ERB.new(File.read(path)).result)[Rails.env] if path.exist?
end

def redis_sidekiq_url
  path = Rails.root.join('config', 'redis.sidekiq.yml')
  YAML.load(ERB.new(File.read(path)).result)[Rails.env] if path.exist?
end

default_redis_sidekiq_url = 'redis://localhost:6379'

Sidekiq.configure_server do |config|
  config.redis = {
    url: redis_resque_url || redis_sidekiq_url || default_redis_sidekiq_url
  }
end

Sidekiq.configure_client do |config|
  config.redis = {
    url: redis_sidekiq_url || redis_resque_url || default_redis_sidekiq_url
  }
end

schedule_file = Rails.root.join('config/sidekiq_cron.yml')

Sidekiq.configure_server do |config|
  config.on(:startup) do
    if schedule_file.exist?
      Sidekiq::Cron::Job.load_from_hash(YAML.load_file(schedule_file))
    end
  end
end

module RequestStore
  module Sidekiq
    class ServerMiddleware
      def call(worker, job, queue)
        ::RequestStore.begin!
        yield
      ensure
        ::RequestStore.end!
        ::RequestStore.clear!
      end

      if Rails.env.test?
        require 'sidekiq/testing'
        ::Sidekiq::Testing.server_middleware.add(self)
      end
    end
  end
end

# Sidekiq::Extensions.enable_delay! was removed in Sidekiq 6+

# Symbol args are used throughout the codebase for action dispatch in workers.
# Workers' perform methods convert string args back to symbols as needed.
Sidekiq.strict_args!(false)
