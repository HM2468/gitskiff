# frozen_string_literal: true

require 'json_schemer'

# Validates API v2 responses against the bundled OpenAPI document — the same
# source `bin/rails api:docs:check` verifies. Replaces the old out-of-process helper's
# HTTP fetch of /openapi.json (docs/testing/integration_test_plan.md §4).
module IntegrationTests
  module OpenAPI
    module_function

    # Bundled from docs/api/v2/ (root + components + paths), cached per process
    def document
      OpenapiDocument.fetch('v2')
    end

    def schemer
      @schemer ||= JSONSchemer.openapi(document)
    end

    # JSON pointer of the response schema for (verb, path template, status),
    # following a $ref into components/responses
    def response_schema_pointer(verb, path, status)
      operation = document.dig('paths', path, verb.to_s)
      raise "Operation #{verb.upcase} #{path} is not documented" unless operation

      responses = operation['responses'] || {}
      code = responses.key?(status.to_s) ? status.to_s : 'default'
      response = responses[code]
      raise "#{verb.upcase} #{path} documents no #{status} response" unless response

      base = "#/paths/#{escape(path)}/#{verb}/responses/#{code}"
      if (ref = response['$ref'])
        base = ref
        response = document.dig(*ref.delete_prefix('#/').split('/'))
      end
      return nil unless response&.dig('content', 'application/json', 'schema')

      "#{base}/content/application~1json/schema"
    end

    # JSON pointer token, percent-encoded for use in a URI fragment ({ } in path templates)
    def escape(token)
      URI.encode_uri_component(token.gsub('~', '~0').gsub('/', '~1'))
    end
  end
end
