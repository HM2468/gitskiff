# frozen_string_literal: true

module TicketFields
  class FieldCommonError < StandardError; end

  class ValidateService
    attr_accessor :params

    def initialize(params)
      @params = params
    end

    def validate!
      return unless params[:ticket_field_values].present?

      field_ids = params[:ticket_field_values].map { |fv| fv[:field_id] }
      fields = TicketField.where(id: field_ids)
      fields = fields.where(ticket_field_set_id: params[:field_set_id]) if params[:field_set_id].present?
      fields = fields.index_by(&:id)
      field_values = params[:ticket_field_values].index_by { |fv| fv[:field_id] }

      fields.each_value do |field|
        fv = field_values[field.id]
        value = fv&.dig(:value)
        raise FieldCommonError, "\"#{field.display_name}\" is a required field" if field.is_required? && value.blank?
        next if value.blank? || !params[:validate_values]

        validate_value_type!(field, value)
      end
    end

    def self.valid_date(date_str)
      separator = %w[- / .].find { |s| date_str.include?(s) }
      return false if separator.nil?

      parts = date_str.split(separator)
      return false unless parts.length == 3 && parts[0].length == 4 && parts[1].length == 2 && parts[2].length == 2

      Date.parse(date_str)
      true
    rescue ArgumentError
      false
    end

    def self.valid_number(number)
      Float(number)
      true
    rescue ArgumentError, TypeError
      false
    end

    private

    def validate_value_type!(field, value)
      case field.value_type
      when 'date', 'datetime'
        raise FieldCommonError, "#{field.display_name} format should be: YYYY-MM-DD" unless self.class.valid_date(value.to_s)
      when 'number'
        raise FieldCommonError, "#{field.display_name} must be a numeric type" unless self.class.valid_number(value)
      when 'enum'
        options = Array(field.options)
        values = value.to_s.split(/;/)
        raise FieldCommonError, "#{field.display_name} only allows entering a single option value" if values.count > 1
        raise FieldCommonError, "#{field.display_name} contains values outside the options" unless valid_options(options, value.to_s)
      when 'multi_enum'
        options = Array(field.options)
        raise FieldCommonError, "#{field.display_name} contains values outside the options" unless valid_options(options, value.to_s)
      end
    end

    def valid_options(options, value)
      parsed = options.is_a?(String) ? (JSON.parse(options) rescue []) : options
      values = value.split(/;/)
      values.all? { |v| parsed.any? { |opt| v == opt['value'] } }
    end
  end
end
