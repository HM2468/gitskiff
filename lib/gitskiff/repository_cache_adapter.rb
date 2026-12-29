# frozen_string_literal: true

module Gitskiff
  module RepositoryCacheAdapter
    extend ActiveSupport::Concern
    include Gitskiff::Utils::StrongMemoize

    class_methods do
      # Caches truthy values from the method. All values are strongly memoized,
      # and cached in SafeRequestStore.
      #
      # Currently only used to cache `exists?` since stale false values are
      # particularly troublesome. This can occur, for example, when an NFS mount
      # is temporarily down.
      #
      # This only works for methods that do not take any arguments.
      #
      # name - The name of the method to be cached.
      def cache_method_asymmetrically(name)
        uncached_name = alias_uncached_method(name)

        define_method(name) do
          cache_method_output_asymmetrically(name) do
            __send__(uncached_name) # rubocop:disable GitskiffSecurity/PublicSend
          end
        end
      end

      # Prepends "_uncached_" to the target method name
      #
      # Returns the uncached method name
      def alias_uncached_method(name)
        uncached_name = :"_uncached_#{name}"

        alias_method(uncached_name, name)

        uncached_name
      end
    end

    # SafeRequestStore-backed RepositoryCache to be used. Should be overridden by
    # the including class
    def request_store_cache
      raise NotImplementedError
    end

    # RepositoryCache to be used. Should be overridden by the including class
    def cache
      raise NotImplementedError
    end

    # List of cached methods. Should be overridden by the including class
    def cached_methods
      raise NotImplementedError
    end

    # Caches truthy values from the supplied block. All values are strongly
    # memoized, and cached in SafeRequestStore.
    #
    # Currently only used to cache `exists?` since stale false values are
    # particularly troublesome. This can occur, for example, when an NFS mount
    # is temporarily down.
    #
    # name - The name of the method to be cached.
    def cache_method_output_asymmetrically(name, &block)
      memoize_method_output(name) do
        request_store_cache.fetch(name) do
          cache.fetch_without_caching_false(name, &block)
        end
      end
    end

    # Strongly memoizes the supplied block. Returns nil, memoizing nothing, when
    # the repository does not exist.
    #
    # name - The name of the method to be cached.
    def memoize_method_output(name, &block)
      strong_memoize(memoizable_name(name), &block)
    rescue GitObject::Repository::NoRepository
      # Also raised for an existing repository, for example on a missing HEAD
      nil
    end

    # Expires the caches of a specific set of methods
    def expire_method_caches(methods)
      methods.each do |name|
        next unless cached_methods.include?(name.to_sym)

        cache.expire(name)

        clear_memoization(memoizable_name(name))
      end

      expire_request_store_method_caches(methods)
    end

    private

    def memoizable_name(name)
      "#{name.to_s.tr('?!', '')}"
    end

    def expire_request_store_method_caches(methods)
      methods.each do |name|
        request_store_cache.expire(name)
      end
    end
  end
end
