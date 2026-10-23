# frozen_string_literal: true

module JsonbFields
  extend ActiveSupport::Concern

  SECRET_MASK = '[FILTERED]'
  SENSITIVE_KEY = /(?:authorization|cookie|password|credential|signature|(?:api[_-]?key|token|secret)\z)/i

  included do
    class_attribute :jsonb_definitions, default: {}
    before_validation :normalize_jsonb_fields
    validate :validate_jsonb_fields
    before_save :encrypt_jsonb_secrets
  end

  class_methods do
    def jsonb_fields(column, schema, accessors: true, redact: false)
      self.jsonb_definitions = jsonb_definitions.merge(column.to_sym => { schema:, redact: })
      self.filter_attributes += [ column ] if redact || schema.secret_keys.any?
      return unless accessors

      schema.fields.each do |key, spec|
        define_method(key) do
          raw = self[column].is_a?(Hash) ? self[column][key] : nil
          raw = spec[:default].deep_dup if raw.nil? && spec.key?(:default)
          if spec[:type] == :secret
            raw.present? ? SECRET_MASK : nil
          elsif spec[:type] == :datetime && raw.is_a?(String)
            Time.iso8601(raw)
          else
            raw
          end
        rescue ArgumentError
          raw
        end
        define_method("#{key}=") do |value|
          current = self[column].is_a?(Hash) ? self[column].dup : {}
          current[key] = value
          self[column] = current
        end
      end
    end
  end

  # Explicit access for adapter code; normal accessors and serialization mask secrets.
  def secret_value(column, key)
    schema = jsonb_definitions.fetch(column.to_sym).fetch(:schema)
    raise ArgumentError, 'Not a declared secret' unless schema.secret_keys.include?(key.to_s)

    raw = self[column]&.dig(key.to_s)
    return if raw.blank?
    return raw unless encrypted_jsonb_value?(column, key.to_s, raw)

    ActiveRecord::Encryption.encryptor.decrypt(raw)
  end

  def serializable_hash(options = nil)
    super.tap do |result|
      jsonb_definitions.each do |column, definition|
        value = result[column.to_s]
        next unless value.is_a?(Hash)

        value = self.class.redact_payload(value) if definition[:redact]
        value = value.except(*definition[:schema].secret_keys)
        result[column.to_s] = value
      end
      jsonb_definitions.each_value do |definition|
        definition[:schema].secret_keys.each { |key| result[key] = SECRET_MASK if result.key?(key) }
      end
    end
  end

  def self.redact_payload(value)
    case value
    when Hash
      value.to_h { |key, item| [ key, SENSITIVE_KEY.match?(key.to_s) ? SECRET_MASK : redact_payload(item) ] }
    when Array then value.map { |item| redact_payload(item) }
    else value
    end
  end

  class_methods do
    def redact_payload(value) = JsonbFields.redact_payload(value)
  end

  private

  def normalize_jsonb_fields
    @jsonb_errors = []
    jsonb_definitions.each do |column, definition|
      result = definition[:schema].normalize(self[column])
      value = definition[:redact] ? JsonbFields.redact_payload(result.value) : result.value
      self[column] = value if self[column] != value
      result.errors.each { |path, type, options| @jsonb_errors << [ column, path, type, options ] }
    end
  end

  def validate_jsonb_fields
    @jsonb_errors&.each { |column, path, type, options| errors.add(column, type, field: path, **options) }
  end

  def encrypt_jsonb_secrets
    jsonb_definitions.each do |column, definition|
      next if definition[:schema].secret_keys.empty?

      values = self[column].dup
      definition[:schema].secret_keys.each do |key|
        raw = values[key]
        stored = attribute_in_database(column)&.dig(key)
        if raw == SECRET_MASK
          stored ? values[key] = stored : values.delete(key)
        elsif raw.blank?
          values.delete(key)
        elsif !encrypted_jsonb_value?(column, key, raw)
          values[key] = encrypt_secret(raw, stored)
          (@encrypted_jsonb_values ||= {})[[ column.to_sym, key ]] = values[key]
        end
      end
      self[column] = values if self[column] != values
    end
  end

  def encrypted_jsonb_value?(column, key, raw)
    stored = attribute_in_database(column)&.dig(key)
    (stored.present? && stored == raw) || @encrypted_jsonb_values&.fetch([ column.to_sym, key ], nil) == raw
  end

  def encrypt_secret(raw, stored)
    return stored if stored.present? && ActiveRecord::Encryption.encryptor.decrypt(stored) == raw

    ActiveRecord::Encryption.encryptor.encrypt(raw)
  end
end
