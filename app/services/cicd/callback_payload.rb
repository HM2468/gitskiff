# frozen_string_literal: true

module Cicd
  # Validates and normalizes one callback body (docs/design/cicd_design.md 8.2):
  # every field is optional; top-level fields describe the main run, checks[]
  # items its child checks by key. Any invalid field rejects the whole
  # callback, so nothing is applied partially. Unknown fields are ignored.
  class CallbackPayload
    STATUSES = [ CheckLifecycle::IN_PROGRESS, CheckLifecycle::COMPLETED ].freeze
    MAX_SUMMARY = 65_535
    MAX_EXTERNAL_ID = 512
    MAX_URL = 2048

    Update = Data.define(:status, :conclusion, :details_url, :summary, :external_id)

    attr_reader :errors, :main, :checks

    def initialize(json)
      @errors = {}
      @checks = {}
      data = parse(json)
      return unless data

      @main = update(data, 'run')
      items = data['checks']
      return if items.nil?
      return error('checks', 'must be an array of at most 50 objects') unless items.is_a?(Array) && items.size <= Cicd::Schema::MAX_CHECKS

      items.each_with_index do |item, index|
        path = "checks[#{index}]"
        next error(path, 'must be an object') unless item.is_a?(Hash)

        key = item['key']
        next error("#{path}.key", 'must be a check key') unless key.is_a?(String) && Gitskiff::Regex::CICD_NAME.match?(key)
        next error("#{path}.key", 'is repeated') if @checks.key?(key)

        @checks[key] = update(item, path)
      end
    end

    def valid? = errors.empty?

    private

    def parse(json)
      data = JSON.parse(json.to_s, max_nesting: 5)
      return data if data.is_a?(Hash)

      error('body', 'must be a JSON object')
      nil
    rescue JSON::ParserError
      error('body', 'must be valid JSON')
      nil
    end

    def update(item, path)
      status = string(item, 'status', path) { |value| STATUSES.include?(value) }
      conclusion = string(item, 'conclusion', path) { |value| CheckLifecycle::CONCLUSIONS.include?(value) }
      if status == CheckLifecycle::COMPLETED && conclusion.nil?
        error("#{path}.conclusion", 'is required when completed')
      elsif conclusion && status != CheckLifecycle::COMPLETED
        error("#{path}.conclusion", 'is only allowed when completed')
      end
      Update.new(status:, conclusion:, details_url: string(item, 'details_url', path) { |value| link?(value) },
                 summary: string(item, 'summary', path) { |value| value.length <= MAX_SUMMARY },
                 external_id: string(item, 'external_id', path) { |value| value.present? && value.length <= MAX_EXTERNAL_ID })
    end

    # nil when absent or null; records an error when not a valid string
    def string(item, key, path)
      value = item[key]
      return if value.nil?
      return value if value.is_a?(String) && yield(value)

      error("#{path}.#{key}", 'is invalid')
      nil
    end

    # An http(s) link without credentials; unlike Cicd::HttpUrl.safe a query
    # is allowed, since CI log links carry one (e.g. ?selected-node=27)
    def link?(value)
      uri = URI.parse(value)
      uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? && value.length <= MAX_URL && !value.match?(/[[:cntrl:]]/)
    rescue URI::InvalidURIError
      false
    end

    def error(path, message)
      @errors[path] = [ message ]
    end
  end
end
