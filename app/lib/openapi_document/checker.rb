# frozen_string_literal: true

# Consistency check between the bundled OpenAPI document and the code:
#   - every api/<version> route has a documented operation, and vice versa
#   - each operation's x-required-scope matches the controller's requires_scope
#   - every $ref resolves inside the document
#   - path parameters are declared on each operation (never on the path item,
#     which Swagger UI's try-it-out does not fill in) and cover every {template}
# Run via `bin/rails api:docs:check`.
class OpenapiDocument
  class Checker
    HTTP_METHODS = %w[get post put patch delete].freeze
    # The spec itself and the JSON 404 catch-all are not API operations
    UNDOCUMENTED_CONTROLLERS = %w[openapi routing_errors].freeze

    attr_reader :version, :doc, :errors

    def initialize(version)
      @version = version
      @doc     = OpenapiDocument.build(version)
      @errors  = []
    end

    def run
      check_routes
      check_unrouted_operations
      check_refs
      check_path_parameters
      self
    end

    def ok?
      errors.empty?
    end

    def summary
      operations = doc['paths'].sum { |_, item| item.slice(*HTTP_METHODS).size }
      "routes=#{routes.size} operations=#{operations} schemas=#{doc.dig('components', 'schemas')&.size.to_i}"
    end

    private

    # [verb, openapi_path, controller, action] for every documented API route
    def routes
      @routes ||= Rails.application.routes.routes.filter_map do |route|
        controller = route.defaults[:controller]
        next unless controller&.start_with?("api/#{version}/")
        next if UNDOCUMENTED_CONTROLLERS.include?(controller.delete_prefix("api/#{version}/"))

        path = route.path.spec.to_s.delete_prefix("/api/#{version}")
                    .sub('(.:format)', '').gsub(/:(\w+)/, '{\1}')
        [ route.verb.downcase, path, controller, route.defaults[:action] ]
      end
    end

    def check_routes
      routes.each do |verb, path, controller, action|
        op = doc.dig('paths', path, verb)
        next errors << "undocumented #{verb.upcase} #{path}" unless op

        klass = "#{controller}_controller".camelize.constantize
        resource, access = klass.scope_requirements[action] || klass.scope_requirements['*']
        expected = resource && "#{resource}:#{access}"
        next if op['x-required-scope'] == expected

        errors << "scope mismatch #{verb.upcase} #{path}: code=#{expected.inspect} doc=#{op['x-required-scope'].inspect}"
      end
    end

    def check_unrouted_operations
      routed = routes.to_set { |verb, path| [ verb, path ] }
      doc['paths'].each do |path, item|
        item.slice(*HTTP_METHODS).each_key do |verb|
          errors << "unrouted #{verb.upcase} #{path}" unless routed.include?([ verb, path ])
        end
      end
    end

    def check_refs
      refs = []
      collect_refs(doc, refs)
      refs.uniq.each do |ref|
        errors << "unresolved $ref #{ref}" unless ref.start_with?('#/') && doc.dig(*ref.delete_prefix('#/').split('/'))
      end
    end

    def check_path_parameters
      doc['paths'].each do |path, item|
        errors << "path-level parameters on #{path}: move them into each operation" if item.key?('parameters')

        templates = path.scan(/\{(\w+)\}/).flatten
        item.slice(*HTTP_METHODS).each do |verb, op|
          declared = (op['parameters'] || []).map { |param| resolve(param) }
                                             .filter_map { |param| param['name'] if param['in'] == 'path' }
          (templates - declared).each { |name| errors << "undeclared path parameter {#{name}} on #{verb.upcase} #{path}" }
        end
      end
    end

    def resolve(node)
      ref = node['$ref']
      ref ? doc.dig(*ref.delete_prefix('#/').split('/')) || {} : node
    end

    def collect_refs(node, refs)
      case node
      when Hash  then node.each { |key, value| key == '$ref' ? refs << value : collect_refs(value, refs) }
      when Array then node.each { |value| collect_refs(value, refs) }
      end
    end
  end
end
