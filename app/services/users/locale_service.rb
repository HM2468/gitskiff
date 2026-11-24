# frozen_string_literal: true

module Users
  # Persists and retrieves a user's preferred UI locale in Redis.
  #
  # Locale is stored with a 7-day TTL so it survives page refreshes
  # but is cleared after a week of inactivity.
  #
  # Usage:
  #   svc = Users::LocaleService.new(current_user.id)
  #   svc.set('zh-CN')
  #   svc.get          # => 'zh-CN'
  #   svc.exists?      # => true
  class LocaleService
    REDIS_KEY_PREFIX = 'user-lang'
    TTL              = 7.days
    DEFAULT_LOCALE   = 'en'
    AVAILABLE_LOCALES = %w[en zh-CN].freeze
    # Mirror of the stored locale for the gateway, which picks the language
    # of its static error pages from it (docker/nginx/conf.d/gitskiff.conf)
    COOKIE           = 'locale'

    def initialize(user_id)
      @user_id = user_id
    end

    def get
      locale = Rails.cache.read(cache_key)
      AVAILABLE_LOCALES.include?(locale) ? locale : DEFAULT_LOCALE
    end

    def set(locale)
      locale = DEFAULT_LOCALE unless AVAILABLE_LOCALES.include?(locale.to_s)
      Rails.cache.write(cache_key, locale.to_s, expires_in: TTL)
    end

    def exists?
      Rails.cache.exist?(cache_key)
    end

    private

    def cache_key
      "#{REDIS_KEY_PREFIX}:#{@user_id}"
    end
  end
end
