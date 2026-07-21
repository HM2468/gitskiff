module TicketViews
  class ValidateServiceError < StandardError; end

  class ValidateService
    attr_reader :filter_type, :team

    def initialize(team, filter_type)
      @filter_type = filter_type
      @team = team
      raise ValidateServiceError, 'Incorrect type' unless %w[TicketView].include?(filter_type)
    end

    def validate_filter!(filter)
      filter = TicketView.new(filter) if filter.is_a?(Hash)
      return true if filter.valid?
      raise ValidateServiceError, filter.errors.messages.values.join
    end

    def validate_ticket_conditions!(condition_params)
      condition_params = [ condition_params ] if condition_params.is_a?(Hash)
      return true if condition_params.blank?

      ticket_custom_conditions = []
      condition_params.each do |con|
        unless TicketViewCondition::TICKET_SUPPORT_PROPERTIES.include?(con[:property])
          raise ValidateServiceError, 'Unsupported query attribute'
        end

        ticket_support_comparator_check!(con)

        if con[:property] == TicketViewCondition::TICKET_CUSTOM_FIELD
          ticket_custom_conditions << con
        else
          check_ticket_property_and_value_type_for_system!(con)
        end
      end

      return true if ticket_custom_conditions.blank?
      check_ticket_property_and_value_type_for_custom!(ticket_custom_conditions)
    end

    private

    def ticket_support_comparator_check!(con)
      return true if TicketViewCondition::TICKET_SYSTEM_FILTER_CONDITIONS.include?(con[:property])

      unless TicketViewCondition::TICKET_SUPPORT_COMPARATOR.include?(con[:comparator])
        raise ValidateServiceError, 'Unsupported comparison operator'
      end

      comparator        = con[:comparator]
      property          = con[:property]
      field_type_suffix = con[:field_type].to_s

      case comparator
      when TicketViewCondition::CONTAINS              then check_ticket_contains!(property, field_type_suffix)
      when TicketViewCondition::NOT_CONTAIN           then check_ticket_not_contain!(property, field_type_suffix)
      when TicketViewCondition::LESS_THAN             then check_ticket_less_than!(property, field_type_suffix)
      when TicketViewCondition::GREATER_THAN          then check_ticket_greater_than!(property, field_type_suffix)
      when TicketViewCondition::GREATER_THAN_OR_EQUAL then check_ticket_greater_than_or_equal!(property, field_type_suffix)
      when TicketViewCondition::LESS_THAN_OR_EQUAL    then check_ticket_less_than_or_equal!(property, field_type_suffix)
      when TicketViewCondition::EQUAL                 then check_ticket_equal!(property, field_type_suffix)
      when TicketViewCondition::NOT_EQUAL             then check_ticket_not_equal!(property, field_type_suffix)
      when TicketViewCondition::BETWEEN               then check_ticket_between!(property, field_type_suffix)
      else
        raise ValidateServiceError, 'Query field does not match query comparison operator'
      end
    end

    TicketViewCondition::TICKET_SUPPORT_COMPARATOR.each do |comparator|
      define_method "check_ticket_#{comparator}!" do |property, field_type = ''|
        _property = field_type.empty? ? property : "#{property}_#{field_type}"
        support_properties = "TicketViewCondition::TICKET_#{comparator.upcase}_SUPPORT_PROPERTIES".constantize rescue []
        return true if support_properties.include?(_property)
        raise ValidateServiceError, ('%{property} does not support %{comparator} query' % { comparator:, property: _property })
      end
    end

    def check_ticket_property_and_value_type_for_system!(condition)
      if ![ TicketViewCondition::CONTAINS, TicketViewCondition::NOT_CONTAIN ].include?(condition[:comparator]) && condition[:value].is_a?(Array)
        raise ValidateServiceError, 'Array Type Query Values Only Supported in Containment Relationships'
      end

      if !TicketViewCondition::MULTI_VALUE_TICKET_PROPERTIES.include?(condition[:property]) && condition[:value].is_a?(Array)
        raise ValidateServiceError, 'Array Type Query Values Only Supported in Containment Relationships'
      end

      if condition[:property] == TicketViewCondition::TICKET_DEADLINE_TYPE
        unless TicketViewCondition::TICKET_DEADLINE_TYPE_VALUES.include?(condition[:value])
          raise ValidateServiceError, 'Unsupported overdue type'
        end
      end
    end

    def check_ticket_property_and_value_type_for_custom!(conditions = [])
      return true if conditions.blank?

      ticket_custom_conditions = conditions.index_by { |f| f[:field_id].to_i }
      ticket_custom_field_ids  = ticket_custom_conditions.keys
      ticket_custom_fields     = ticket_custom_field_ids.present? ? TicketField.where(team_id: team.id, id: ticket_custom_field_ids) : TicketField.none

      unless ticket_custom_fields.size == ticket_custom_field_ids.size
        raise ValidateServiceError, 'Invalid custom field'
      end

      ticket_custom_fields.each do |field|
        value = (ticket_custom_conditions[field.id] || {})[:value]
        raise ValidateServiceError, 'Custom field query missing query value' if value.blank?

        unless field.value_type == (ticket_custom_conditions[field.id] || {})[:field_type]
          raise ValidateServiceError, 'Incorrect custom field type'
        end

        unless support_ticket_custom_field_type.include?(field.value_type)
          raise ValidateServiceError, 'Incorrect custom field type'
        end

        unless %w[multi_enum].include?(field.value_type)
          raise ValidateServiceError, 'Incorrect query value' if value.is_a?(Array)
        end
      end
    end

    def support_ticket_custom_field_type
      TicketField::VALUE_TYPES
    end
  end
end
