# frozen_string_literal: true

# Used by Gitskiff::SafeRequestStore
module Gitskiff
  # The methods `begin!`, `clear!`, and `end!` are not defined because they
  # are only called on Gitskiff::SafeRequestStore itself.
  class NullRequestStore
    def store
      {}
    end

    def active?
    end

    def read(key)
    end

    def [](key)
    end

    def write(key, value)
      value
    end

    def []=(key, value)
      value
    end

    def exist?(key)
      false
    end

    def fetch(key, &block)
      yield
    end

    def delete(key, &block)
      yield(key) if block_given?
    end
  end
end
