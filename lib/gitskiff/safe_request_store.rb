# frozen_string_literal: true

module Gitskiff
  # Key-value store scoped to one web request or Sidekiq job, opened with
  # begin! and closed with end! + clear! (Gitskiff::Middleware::RequestStore
  # and the Sidekiq server middleware). Lives on
  # ActiveSupport::IsolatedExecutionState, so it follows the app's isolation
  # level (thread or fiber). Outside a request/job reads miss and writes are
  # dropped (NullRequestStore).
  module SafeRequestStore
    NULL_STORE = Gitskiff::NullRequestStore.new
    DATA_KEY   = :gitskiff_request_store
    ACTIVE_KEY = :gitskiff_request_store_active

    # The live store, used between begin! and end!
    module ActiveStore
      module_function

      def data
        ActiveSupport::IsolatedExecutionState[DATA_KEY] ||= {}
      end

      def read(key)
        data[key]
      end

      def [](key)
        data[key]
      end

      def write(key, value)
        data[key] = value
      end

      def []=(key, value)
        data[key] = value
      end

      def exist?(key)
        data.key?(key)
      end

      def fetch(key)
        data[key] = yield unless exist?(key)
        data[key]
      end

      def delete(key, &block)
        data.delete(key, &block)
      end
    end

    class << self
      # These methods run against NullRequestStore outside a request/job
      delegate :read, :[], :[]=, :exist?, :fetch, :delete, to: :store

      def begin!
        ActiveSupport::IsolatedExecutionState[ACTIVE_KEY] = true
      end

      def end!
        ActiveSupport::IsolatedExecutionState[ACTIVE_KEY] = false
      end

      def clear!
        ActiveSupport::IsolatedExecutionState[DATA_KEY] = {}
      end

      def active?
        ActiveSupport::IsolatedExecutionState[ACTIVE_KEY] || false
      end

      def store
        active? ? ActiveStore : NULL_STORE
      end

      # Accepts an options hash to be compatible with
      # ActiveSupport::Cache::Store#write; the options are ignored.
      def write(key, value, _options = nil)
        store.write(key, value)
      end
    end
  end
end
