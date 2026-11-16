# frozen_string_literal: true

module Tickets
  class CustomizeService
    INT_MAX   = 99_999_999
    FLOAT_MAX = 99_999_999.99999

    def initialize(ticket, field_value_params, team)
      @ticket, @field_value_params, @team = ticket, field_value_params, team
    end

    def create_extra
      return if @field_value_params.blank?

      ActiveRecord::Base.transaction do
        @field_value_params.each { |fvp| upsert_field_value(fvp) }
      end
      @ticket.touch
    end

    def update_extra
      return if @field_value_params.blank?

      ActiveRecord::Base.transaction do
        @field_value_params.each { |fvp| upsert_field_value(fvp) }
      end
    end

    def self.validate_value_int(value)
      return if value.blank?
      Integer(value).to_s
      return ('Cannot exceed %{field_max}' % { field_max: INT_MAX }) if value.to_i > INT_MAX
      return ('Must not be less than %{field_min}' % { field_min: -INT_MAX }) if value.to_i < -INT_MAX
      ''
    rescue ArgumentError, TypeError
      'Invalid Value'
    end

    def self.validate_value_float(value)
      return if value.blank?
      Float(value)
      return ('Cannot exceed %{field_max}' % { field_max: FLOAT_MAX }) if value.to_f > FLOAT_MAX
      ('Must not be less than %{field_min}' % { field_min: -FLOAT_MAX }) if value.to_f < -FLOAT_MAX
    rescue ArgumentError, TypeError
      'Invalid Value'
    end

    private

    def upsert_field_value(fvp)
      field_id = (fvp[:field_id] || fvp[:custom_field_id]).to_i
      field = TicketField.find_by(id: field_id)
      return unless field
      return unless field.ticket_field_set_id == @ticket.field_set_id

      # While the ticket's sprint owns the due date, user submissions for it
      # are rejected (the raise rolls back the whole save); service-generated
      # values (defaults, parent schedule inheritance) are dropped in favor
      # of the sprint sync.
      if field.field_key == Ticket::DEADLINE_FIELD_KEY && @ticket.sprint_managed_deadline?
        raise TicketFields::FieldCommonError, I18n.t('tickets.errors.deadline_managed_by_sprint') unless fvp[:generated]

        return
      end

      raw_value = fvp[:value]
      fv = @ticket.field_values.find_or_initialize_by(field_id: field.id)
      fv.typed_value = coerce_value(field, raw_value)
      fv.save!
    end

    def coerce_value(field, raw)
      case field.value_type
      when 'number'   then raw.blank? ? nil : raw.to_s.to_d
      when 'date'     then raw.blank? ? nil : (Date.parse(raw.to_s) rescue nil)
      when 'datetime' then raw.blank? ? nil : (DateTime.parse(raw.to_s) rescue nil)
      when 'boolean'  then raw.blank? ? nil : ActiveModel::Type::Boolean.new.cast(raw)
      when 'user', 'enum', 'relation' then raw.blank? ? nil : raw.to_i
      when 'multi_enum' then raw # normalized to an int array by TicketFieldValue#typed_value=
      else raw.to_s.strip.presence
      end
    end
  end
end
