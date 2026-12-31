# frozen_string_literal: true

module Users
  # Persists and retrieves a user's color theme in Redis — the same storage
  # and lifetime as Users::LocaleService. The theme is rendered as
  # <html data-theme> and only recolors the app chrome (modules/tokens.css
  # and modules/themes.css).
  #
  # Usage:
  #   svc = Users::ThemeService.new(current_user.id)
  #   svc.set('navy')
  #   svc.get          # => 'navy'
  class ThemeService
    REDIS_KEY_PREFIX = 'user-theme'
    TTL              = 7.days
    DEFAULT_THEME    = 'gray_white'
    # In the order the Theme menu lists them, the default first
    AVAILABLE_THEMES = %w[gray_white airy sage paper navy forest charcoal].freeze

    def initialize(user_id)
      @user_id = user_id
    end

    def get
      theme = Rails.cache.read(cache_key)
      AVAILABLE_THEMES.include?(theme) ? theme : DEFAULT_THEME
    end

    def set(theme)
      theme = DEFAULT_THEME unless AVAILABLE_THEMES.include?(theme.to_s)
      Rails.cache.write(cache_key, theme.to_s, expires_in: TTL)
    end

    private

    def cache_key
      "#{REDIS_KEY_PREFIX}:#{@user_id}"
    end
  end
end
