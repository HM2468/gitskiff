# frozen_string_literal: true

module Tickets
  class CustomizeService
    def initialize(ticket, extra_fields, team)
      @ticket, @extra_fields, @team = ticket, extra_fields, team
    end

    def create_extra
      if @extra_fields.present?
        ActiveRecord::Base.transaction do
          @extra_fields.each do |extra|
            create_extra_by_field(extra, false, skip_touch: true)
          end
        end
        @ticket.touch
      end
    end

    def update_extra
      extra_fields = @extra_fields
      if extra_fields.present?
        ActiveRecord::Base.transaction do
          extra_fields.each do |extra_field|
            extra = @ticket.ticket_extras.find_by(ticket_field_id: extra_field[:ticket_field_id])
            field = @ticket.ticket_fields.find_by(id: extra_field[:ticket_field_id].to_i)
            if extra.present?
              extra.updated_by = @ticket.updated_by
              extra.skip_automation_rule = @ticket.skip_automation_rule
              extra.updated_through_object = @ticket.updated_through_object

              extra.is_update = true
              field_type = @team.ticket_fields.find_by(id: extra_field[:ticket_field_id].to_i).field_type
              case field_type
              when 'single_line'
                extra.update!(value_string: extra_field[:value].to_s.strip)
              when 'date_select'
                extra.update!(value_date: (extra_field[:value].to_date.to_s(:date) rescue nil))
              when 'multiline_text'
                extra.update!(value_text: extra_field[:value].to_s.strip)
              when 'float_input'
                value = extra_field[:value].blank? ? nil : extra_field[:value].to_f
                extra.update!(value_float: value)
              when 'int_input', 'mono_select', 'radio', 'radio_member_type'
                value = extra_field[:value].blank? ? nil : extra_field[:value].to_i
                extra.update!(value_int: value) if check_option(field, extra_field[:value].to_i)
              when 'multi_select', 'checkbox', 'multiple_choice_member_type'
                params_option_ids = extra_field[:value].to_s.split(',').map(&:to_i).uniq
                exist_option_ids = @ticket.ticket_extras.where(ticket_field_id: extra_field[:ticket_field_id].to_i).map(&:value_int).uniq
                new_option_ids = params_option_ids - exist_option_ids
                delete_option_ids = exist_option_ids - params_option_ids
                if delete_option_ids.present?
                  @ticket.ticket_extras.where(ticket_field_id: extra_field[:ticket_field_id].to_i, value_int: delete_option_ids).find_each do |record|
                    record.updated_by = @ticket.updated_by
                    record.skip_automation_rule = @ticket.skip_automation_rule
                    record.updated_through_object = @ticket.updated_through_object
                    record.destroy!
                  end
                end
                new_option_ids.each do |id|
                  @ticket.ticket_extras.create!(
                    ticket_field_id: extra_field[:ticket_field_id], value_int: id.to_i, team_id: @ticket.team_id,
                    updated_by: @ticket.updated_by, skip_automation_rule: @ticket.skip_automation_rule, updated_through_object: @ticket.updated_through_object
                  ) if check_option(field, id.to_i)
                end
              end
            elsif field.present?
              create_extra_by_field(extra_field, true)
            end
          end
        end
      end
    end

    def create_extra_by_field(extra, is_update = false, skip_touch: false)
      ticket_field = @team.ticket_fields.find_by(id: extra[:ticket_field_id])
      value = extra[:value].to_s.strip
      if value.present? && ticket_field.present?
        ticket_extra = case ticket_field.field_type
                       when 'single_line'
                        @ticket.ticket_extras.new(ticket_field_id: extra[:ticket_field_id], value_string: value)
                       when 'date_select'
                        @ticket.ticket_extras.new(ticket_field_id: extra[:ticket_field_id], value_date: (value.to_date.to_s(:date) rescue nil))
                       when 'multiline_text'
                        @ticket.ticket_extras.new(ticket_field_id: extra[:ticket_field_id], value_text: value)
                       when 'float_input'
                        @ticket.ticket_extras.new(ticket_field_id: extra[:ticket_field_id], value_float: value.to_f)
                       when 'int_input', 'mono_select', 'multi_select', 'radio', 'checkbox', 'radio_member_type', 'multiple_choice_member_type'
                        index = 1
                        extra[:value].to_s.split(',').map do |value|
                          next if index > 1
                          index += 1 if ticket_field.field_type == 'radio_member_type'
                          @ticket.ticket_extras.new(ticket_field_id: extra[:ticket_field_id], value_int: value.to_i) if check_option(ticket_field, value.to_i)
                        end
                       end
        if ticket_extra.is_a?(Array)
          ticket_extra = ticket_extra.compact
          ticket_extra.each do |extra|
            extra.updated_by = @ticket.updated_by
            extra.skip_automation_rule = @ticket.skip_automation_rule
            extra.updated_through_object = @ticket.updated_through_object
            extra.is_update = is_update
            extra.skip_touch_ticket = skip_touch
            extra.team_id = @ticket.team_id
            extra.save!
          end
        else
          ticket_extra.updated_by = @ticket.updated_by
          ticket_extra.skip_automation_rule = @ticket.skip_automation_rule
          ticket_extra.updated_through_object = @ticket.updated_through_object
          ticket_extra.is_update = is_update
          ticket_extra.skip_touch_ticket = skip_touch
          ticket_extra.team_id = @ticket.team_id
          ticket_extra.save!
        end
      end
    end

    def check_option(ticket_field, value)
      return true if [ 'multiple_choice_member_type', 'radio_member_type', 'int_input' ].include?(ticket_field.field_type)
      options = JSON.parse(ticket_field.options) rescue []
      return false if options.blank?
      options.each do |option|
        return true if option['id'].to_i == value
      end
      false
    end

    def self.validate_value_int(value)
      return if value.blank?
      begin
        Integer(value).to_s
      rescue
        return 'Invalid Value'

      end
      return ('Cannot exceed %{field_max}' % { field_max: TicketExtra::INT_MAX }) if value.to_i > TicketExtra::INT_MAX
      return ('Must not be less than %{field_min}' % { field_min: -TicketExtra::INT_MAX }) if value.to_i < -TicketExtra::INT_MAX
      ''
    end

    def self.validate_value_float(value)
      return if value.blank?
      begin
        Float(value)
      rescue
        return 'Invalid Value'

      end
      return ('Cannot exceed %{field_max}' % { field_max: TicketExtra::FLOAT_MAX }) if value.to_f > TicketExtra::FLOAT_MAX
      ('Must not be less than %{field_min}' % { field_min: -TicketExtra::FLOAT_MAX }) if value.to_f < -TicketExtra::FLOAT_MAX
    end
  end
end
