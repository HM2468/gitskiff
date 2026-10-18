# frozen_string_literal: true

require 'test_helper'

# Keeps docs/api_v2 in sync with the routes and controller scope
# declarations: every API v2 route is documented with the same
# x-required-scope the controller enforces, and every $ref resolves.
class Api::V2::OpenapiSpecTest < ActiveSupport::TestCase
  PUBLIC_ACTIONS = { 'api/v2/openapi' => %w[show] }.freeze
  # The catch-all 404 handler (*unmatched → routing_errors#show) is not a
  # documentable operation — it exists so unknown paths get the standard
  # JSON error body.
  UNDOCUMENTED_CONTROLLERS = %w[api/v2/routing_errors].freeze

  def doc = @doc ||= OpenapiDocument.build('v2')

  def api_routes
    Rails.application.routes.routes.filter_map do |route|
      controller = route.defaults[:controller]
      next unless controller&.start_with?('api/v2/')
      next if PUBLIC_ACTIONS[controller]&.include?(route.defaults[:action])
      next if UNDOCUMENTED_CONTROLLERS.include?(controller)

      path = route.path.spec.to_s.delete_prefix('/api/v2').sub('(.:format)', '').gsub(/:(\w+)/, '{\1}')
      { verb: route.verb.downcase, path:, controller:, action: route.defaults[:action] }
    end
  end

  test 'every API v2 route is documented with the scope its controller requires' do
    api_routes.each do |r|
      operation = doc.dig('paths', r[:path], r[:verb])
      assert operation, "#{r[:verb].upcase} #{r[:path]} is not documented"

      klass = "#{r[:controller]}_controller".camelize.constantize
      resource, access = klass.scope_requirements[r[:action]] || klass.scope_requirements['*']
      assert resource, "#{klass}##{r[:action]} has no requires_scope"
      assert_equal "#{resource}:#{access}", operation['x-required-scope'],
                   "x-required-scope of #{r[:verb].upcase} #{r[:path]}"
    end
  end

  test 'every documented operation has a route' do
    routed = api_routes.to_set { |r| [ r[:verb], r[:path] ] }
    doc['paths'].each do |path, item|
      item.slice('get', 'post', 'put', 'patch', 'delete').each_key do |verb|
        assert_includes routed, [ verb, path ], "#{verb.upcase} #{path} is documented but not routed"
      end
    end
  end

  test 'every $ref resolves' do
    refs = []
    collect = ->(node) do
      case node
      when Hash  then node.each { |k, v| k == '$ref' ? refs << v : collect.(v) }
      when Array then node.each { |v| collect.(v) }
      end
    end
    collect.(doc)

    refs.uniq.each do |ref|
      assert ref.start_with?('#/'), "external $ref #{ref}"
      assert doc.dig(*ref.delete_prefix('#/').split('/')), "unresolved $ref #{ref}"
    end
  end
end
