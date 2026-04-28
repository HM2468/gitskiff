# encoding: utf-8

# Setting is a config proxy backed by Gitskiff.config (config/settings.yml).
# Mutable lists (resque_backend, new_namespace_list) are persisted in Redis.
module Setting
  # Legacy key constants (kept for backward compatibility with call sites)
  ORDER_SUCCESS      = 'order-success'.freeze
  DEAL_PRIZE         = 'deal-prize'.freeze
  TICKET_FIELD_SETTING = 'ticket_field_setting'.freeze
  NEW_TEAM           = 'new_team'.freeze
  HISTORY_PATH_REDIRECT = 'history_path_redirect_setting'.freeze

  REDIS_RESQUE_BACKEND_KEY  = 'setting:resque_backend_machine_list'.freeze
  REDIS_NEW_NAMESPACE_KEY   = 'setting:new_namespace_list'.freeze

  DEFAULT_BACKEND_MACHINE_LIST = [ [ 'sto1(127.0.0.1)', '127.0.0.1' ] ].freeze
  DEFAULT_NEW_NAMESPACE_LIST   = [ '127.0.0.1' ].freeze

  # Keys that live at a different path in Gitskiff.config than their legacy name
  KEY_MAP = {
    'ticket_field_setting'          => -> { Gitskiff.config.ticket_field_setting },
    'history_path_redirect_setting' => -> { Gitskiff.config.history_path_redirect_setting }
  }.freeze

  class << self
    # Generic config lookup: returns the value at Gitskiff.config.<key>.
    # Settingslogic objects are returned as-is (they inherit from Hash so
    # callers can still use ['key'] bracket access). Returns nil when the
    # key doesn't exist.
    def value_to_json(key)
      k = key.to_s
      return KEY_MAP[k].call if KEY_MAP.key?(k)
      Gitskiff.config.send(k)
    rescue NoMethodError
      nil
    end

    # --- Convenience accessors (previously stored in the settings table) ---

    def get_value(name)
      case name.to_s
      when 'new_team'       then Gitskiff.config.gitskiff.new_team_email.presence
      end
    end

    # Returns a plain struct with a #value method so callers that do
    def get(name)
      val = value_to_json(name)
      OpenStruct.new(value: val)
    end

    # --- Resque backend machine list (Redis-backed) ---

    def get_resque_backend_machine_list
      raw = Sidekiq.redis { |r| r.get(REDIS_RESQUE_BACKEND_KEY) }
      raw ? JSON.parse(raw) : default_resque_backend_list
    rescue
      default_resque_backend_list
    end

    def set_resque_backend_machine_list(value)
      Sidekiq.redis { |r| r.set(REDIS_RESQUE_BACKEND_KEY, value.to_json) }
      value
    rescue
      value
    end

    # --- New namespace routing list (Redis-backed) ---

    def get_new_namespace_route
      raw = Sidekiq.redis { |r| r.get(REDIS_NEW_NAMESPACE_KEY) }
      raw ? JSON.parse(raw) : default_new_namespace_list
    rescue
      default_new_namespace_list
    end

    def get_random_new_namespace_route
      get_new_namespace_route.sample
    end

    def set_new_namespace_route(value)
      Sidekiq.redis { |r| r.set(REDIS_NEW_NAMESPACE_KEY, value.to_json) }
      value
    rescue
      value
    end

    # These were previously included via RepoFeatureAccess on the AR model.
    # Both always return true — feature gating now handled via config.
    def access_push_rules?(_repo_id = nil)
      true
    end

    def access_codeowner?(_repo_id = nil)
      true
    end

    # --- Delegated helpers (previously in RepoFeatureAccess / Setting model) ---

    def get_ssrf_rule_list
      Array(value_to_json(:ssrf_rules_setting))
    rescue => ex
      Gitskiff::AppLogger.info "Setting#get_ssrf_rule_list raise #{ex.message}"
      []
    end

    def watchdog_settings
      value_to_json(:watchdog_settings) || {}
    end

    private

    def default_resque_backend_list
      cfg = Gitskiff.config.resque_backend
      cfg.is_a?(Array) ? cfg : DEFAULT_BACKEND_MACHINE_LIST.dup
    rescue
      DEFAULT_BACKEND_MACHINE_LIST.dup
    end

    def default_new_namespace_list
      cfg = Gitskiff.config.new_namespace_list
      cfg.is_a?(Array) ? cfg : DEFAULT_NEW_NAMESPACE_LIST.dup
    rescue
      DEFAULT_NEW_NAMESPACE_LIST.dup
    end
  end
end
