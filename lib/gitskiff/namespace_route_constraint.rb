# frozen_string_literal: true

module Gitskiff
  class NamespaceRouteConstraint
    PROCESS_CACHE  = LruRedux::TTL::Cache.new(2000, 5 * 60)
    NEGATIVE_CACHE = LruRedux::TTL::Cache.new(5000, 60)

    def initialize(kind: nil)
      @kind = kind
    end

    def matches?(request)
      path = request.path.split('/')[1].to_s
      return false unless Gitskiff::Regex.path_regex.match?(path)
      return false if Gitskiff::NamespaceRegex::RESERVED_NAMESPACE_PATHS.include?(path.downcase)

      key = path.downcase
      return false if NEGATIVE_CACHE[key]

      if (cached = PROCESS_CACHE[key])
        request.env['gitskiff.namespace_id']   = cached[0]
        request.env['gitskiff.namespace_kind'] = cached[1]
        return @kind.nil? || cached[1] == @kind
      end

      ns = Namespace.where('lower(complete_path) = ?', key).select(:id, :kind).first
      if ns
        PROCESS_CACHE[key] = [ns.id, ns.kind]
        request.env['gitskiff.namespace_id']   = ns.id
        request.env['gitskiff.namespace_kind'] = ns.kind
        @kind.nil? || ns.kind == @kind
      else
        NEGATIVE_CACHE[key] = true
        false
      end
    end

    TEAM = new(kind: 'team')
    USER = new(kind: 'user')
    ANY  = new
  end
end
