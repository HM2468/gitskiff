# frozen_string_literal: true

module JsonbFields
  class Schema
    MAX_BYTES = 1.megabyte
    MAX_DEPTH = 12
    MAX_ITEMS = 10_000
    Result = Data.define(:value, :errors)

    attr_reader :fields

    def initialize(fields = nil, allow_unknown: false, **definitions)
      fields ||= definitions
      @fields = fields.transform_keys(&:to_s).transform_values { |spec| spec.is_a?(Symbol) ? { type: spec }.freeze : spec.freeze }.freeze
      @allow_unknown = allow_unknown
    end

    def normalize(input, path: '')
      return Result.new(value: input, errors: [ [ path, :invalid, {} ] ]) unless input.is_a?(Hash)

      errors = []
      unless within_limits?(input)
        return Result.new(value: input, errors: [ [ path, :invalid, {} ] ])
      end
      value = input.deep_stringify_keys
      unless @allow_unknown
        (value.keys - fields.keys).each { |key| errors << [ location(path, key), :inclusion, {} ] }
      end
      fields.each do |key, spec|
        current_path = location(path, key)
        if !value.key?(key) && spec.key?(:default)
          value[key] = spec[:default].deep_dup
        end
        if !value.key?(key) || value[key].nil?
          errors << [ current_path, :blank, {} ] if spec[:required]
          next
        end
        value[key], issues = normalize_value(value[key], spec, current_path)
        errors.concat(issues)
      end
      Result.new(value:, errors:)
    end

    def secret_keys = fields.select { |_key, spec| spec[:type] == :secret }.keys

    private

    def location(path, key) = [ path.presence, key ].compact.join('.')

    def within_limits?(value, depth = 0)
      return false if depth > MAX_DEPTH
      return false if depth.zero? && JSON.generate(value).bytesize > MAX_BYTES

      case value
      when Hash then value.size <= MAX_ITEMS && value.values.all? { |item| within_limits?(item, depth + 1) }
      when Array then value.size <= MAX_ITEMS && value.all? { |item| within_limits?(item, depth + 1) }
      when Numeric then value.finite?
      else value.nil? || value.is_a?(String) || value == true || value == false || value.is_a?(Time) || value.is_a?(DateTime)
      end
    rescue JSON::GeneratorError, JSON::NestingError
      false
    end

    def normalize_value(raw, spec, path)
      errors = []
      value = cast(raw, spec[:type])
      return [ raw, [ [ path, :invalid, {} ] ] ] unless valid_type?(value, spec[:type])

      empty = value.is_a?(String) ? value.strip.empty? : value.respond_to?(:empty?) && value.empty?
      errors << [ path, :blank, {} ] if spec[:required] && empty
      errors << [ path, :inclusion, {} ] if spec[:in] && !spec[:in].include?(value)
      errors << [ path, :too_long, { count: spec[:max] } ] if spec[:max] && value.length > spec[:max]
      errors << [ path, :greater_than_or_equal_to, { count: spec[:min] } ] if spec[:min] && value < spec[:min]
      errors << [ path, :less_than_or_equal_to, { count: spec[:maximum] } ] if spec[:maximum] && value > spec[:maximum]
      errors << [ path, :invalid, {} ] if spec[:pattern] && !spec[:pattern].match?(value)
      if spec[:type] == :datetime
        Date.iso8601(value[0, 10])
        Time.iso8601(value)
        errors << [ path, :invalid, {} ] if spec[:offset] && !value.match?(Gitskiff::Regex::ISO8601_ZONE_OFFSET)
      elsif spec[:type] == :hash && spec[:schema]
        result = spec[:schema].normalize(value, path:)
        value, nested_errors = result.value, result.errors
        errors.concat(nested_errors)
      elsif spec[:type] == :array
        errors << [ path, :too_long, { count: spec[:max_items] } ] if spec[:max_items] && value.size > spec[:max_items]
        if spec[:of]
          value = value.each_with_index.map do |item, index|
            item_path = "#{path}[#{index}]"
            if spec[:of].is_a?(Schema)
              result = spec[:of].normalize(item, path: item_path)
              errors.concat(result.errors)
              result.value
            else
              cast_item, item_errors = normalize_value(item, { type: spec[:of] }, item_path)
              errors.concat(item_errors)
              cast_item
            end
          end
        end
        errors << [ path, :inclusion, {} ] if spec[:values] && (value - spec[:values]).any?
      end
      [ value, errors ]
    rescue ArgumentError, TypeError
      [ raw, [ [ path, :invalid, {} ] ] ]
    end

    def valid_type?(value, type)
      case type
      when :string, :secret, :datetime then value.is_a?(String)
      when :integer then value.is_a?(Integer)
      when :number then value.is_a?(Numeric) && value.finite?
      when :boolean then value == true || value == false
      when :array then value.is_a?(Array)
      when :hash then value.is_a?(Hash)
      else false
      end
    end

    def cast(value, type)
      case type
      when :integer then value.is_a?(String) ? Integer(value, 10) : value
      when :number then value.is_a?(String) ? Float(value) : value
      when :boolean then { 'true' => true, 'false' => false }.fetch(value, value)
      when :datetime then value.respond_to?(:iso8601) ? value.iso8601(6) : value
      else value
      end
    rescue ArgumentError, TypeError
      value
    end
  end
end
