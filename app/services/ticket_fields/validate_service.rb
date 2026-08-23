# frozen_string_literal: true

module TicketFields
  class FieldCommonError < StandardError; end

  class ValidateService
    attr_accessor :params

    def initialize(params)
      @params = params
    end

    def validate!
      return unless params[:ticket_field_values].present? || create_mode?

      validate_field_membership!

      fields = fields_to_validate.index_by(&:id)
      field_values = (params[:ticket_field_values] || []).index_by { |fv| fv[:field_id] }

      fields.each_value do |field|
        fv = field_values[field.id]
        value = fv&.dig(:value)
        raise FieldCommonError, "\"#{field.display_name}\" is a required field" if field.is_required? && value.blank?
        # Service-generated values (defaults, inherited schedules) are already
        # typed; only raw caller input needs format validation.
        next if value.blank? || !params[:validate_values] || fv[:generated]

        validate_value_type!(field, value)
      end
    end

    private

    # A field value for a field that belongs to another ticket type is a
    # caller error — reject instead of silently dropping it.
    def validate_field_membership!
      return if params[:field_set_id].blank?

      provided = (params[:ticket_field_values] || []).map { |fv| fv[:field_id].to_i }
      allowed = TicketField.where(ticket_field_set_id: params[:field_set_id]).pluck(:id)
      unknown = provided - allowed

      raise FieldCommonError, 'Field values contain fields that do not belong to this ticket type' if unknown.any?
    end

    private

    # Create mode: validate against every field of the ticket type, so that
    # required fields the caller did not send are still rejected.
    def create_mode?
      params[:require_all_fields] == true && params[:field_set_id].present?
    end

    def fields_to_validate
      return TicketField.where(ticket_field_set_id: params[:field_set_id]) if create_mode?

      field_ids = (params[:ticket_field_values] || []).map { |fv| fv[:field_id] }
      scope = TicketField.where(id: field_ids)
      scope = scope.where(ticket_field_set_id: params[:field_set_id]) if params[:field_set_id].present?
      scope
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

    # The wire contract for enum / multi_enum is the option ID (as stored by
    # Tickets::CustomizeService); validate IDs against the field's options.
    def validate_value_type!(field, value)
      case field.value_type
      when 'date', 'datetime'
        raise FieldCommonError, "#{field.display_name} format should be: YYYY-MM-DD" unless self.class.valid_date(value.to_s)
      when 'number'
        raise FieldCommonError, "#{field.display_name} must be a numeric type" unless self.class.valid_number(value)
      when 'enum'
        ids = Array(value.to_s.split(/[,;]/).filter_map(&:presence))
        raise FieldCommonError, "#{field.display_name} only allows entering a single option value" if ids.count > 1
        unless valid_option_ids?(field, ids)
          raise FieldCommonError, "#{field.display_name} contains values outside the options"
        end
      when 'multi_enum'
        ids = value.is_a?(Array) ? value.map(&:to_s) : value.to_s.split(/[,;]/)
        ids = ids.filter_map(&:presence)
        unless valid_option_ids?(field, ids)
          raise FieldCommonError, "#{field.display_name} contains values outside the options"
        end
      end
    end

    def valid_option_ids?(field, ids)
      return true if parse_options(field).blank? # no options defined: nothing to validate against

      allowed = parse_options(field).map { |opt| opt['id'].to_s }
      ids.all? { |id| allowed.include?(id.to_s.strip) }
    end

    def parse_options(field)
      parsed = field.options.is_a?(String) ? (JSON.parse(field.options) rescue []) : Array(field.options)
      parsed.is_a?(Array) ? parsed : []
    end
  end
end
