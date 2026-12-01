# frozen_string_literal: true

module Gitskiff
  class NamespaceRouteConstraint
    # Per-process LRU caches with TTL; size is a byte budget, not an entry count
    PROCESS_CACHE  = ActiveSupport::Cache::MemoryStore.new(size: 1.megabyte,  expires_in: 5.minutes)
    NEGATIVE_CACHE = ActiveSupport::Cache::MemoryStore.new(size: 2.megabytes, expires_in: 1.minute)

    def initialize(kind: nil)
      @kind = kind
    end

    def matches?(request)
      path = request.path.split('/')[1].to_s
      return false unless Gitskiff::Regex::NAMESPACE_PATH.match?(path)
      return false if Gitskiff::PathRegex::RESERVED_NAMESPACE_PATHS.include?(path.downcase)

      key = path.downcase
      return false if NEGATIVE_CACHE.read(key)

      if (cached = PROCESS_CACHE.read(key))
        request.env['gitskiff.namespace_id']   = cached[0]
        request.env['gitskiff.namespace_kind'] = cached[1]
        return @kind.nil? || cached[1] == @kind
      end

      ns = Namespace.where('lower(complete_path) = ?', key).select(:id, :kind).first
      if ns
        PROCESS_CACHE.write(key, [ ns.id, ns.kind ])
        request.env['gitskiff.namespace_id']   = ns.id
        request.env['gitskiff.namespace_kind'] = ns.kind
        @kind.nil? || ns.kind == @kind
      else
        NEGATIVE_CACHE.write(key, true)
        false
      end
    end

    TEAM = new(kind: 'team')
    USER = new(kind: 'user')
    ANY  = new
  end
end
