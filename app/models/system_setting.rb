# frozen_string_literal: true

# Instance-wide key/value settings edited in the admin panel. A key without a
# row falls back to its config/settings.yml default.
class SystemSetting < ActiveRecord::Base
  CACHE_KEY = 'system_settings/v1'

  validates :key, presence: true, uniqueness: true

  after_commit { Rails.cache.delete(CACHE_KEY) }

  class << self
    # Self sign-up at /signup; private deployments turn it off and let super
    # admins create accounts (Admin::UsersController)
    def signup_enabled?
      fetch('signup_enabled', Settings.gitskiff.signup_enabled) == true
    end

    def signup_enabled=(enabled)
      put('signup_enabled', enabled == true)
    end

    def fetch(key, default)
      values.fetch(key, default)
    end

    def put(key, value)
      find_or_initialize_by(key:).update!(value:)
    end

    private

    def values
      Rails.cache.fetch(CACHE_KEY) { pluck(:key, :value).to_h }
    end
  end
end
