module TicketViews
  module BaseService
    private

    def remove_duplicate!(conditions_params = nil)
      return [] if conditions_params.blank?
      conditions_params.index_by do |con|
        con = con.symbolize_keys
        "#{con[:property]}#{con[:comparator]}#{con[:value]}#{con[:field_id]}#{con[:field_type]}"
      end.values
    end

    def check_ticket_conditions!(conditions_params = nil)
      return true if conditions_params.blank?
      TicketViews::ValidateService.new(team, filter_type).validate_ticket_conditions!(conditions_params)
    end

    def format_conditions!(conditions_params = nil)
      return [] if conditions_params.blank?
      standard_con = []

      to_many = ->(con) {
        common = con.slice(:property, :field_id, :field_type, :comparator)
        con[:value].flatten.map { |v| { value: v }.merge(common) }
      }

      conditions_params.each do |con|
        if TicketViewCondition::TICKET_SYSTEM_FILTER_CONDITIONS.include?(con[:property])
          con[:value]      = nil
          con[:comparator] = nil
        end

        if con[:value].is_a?(Array)
          standard_con += to_many.(con)
        else
          standard_con << con
        end
      end

      standard_con
    end
  end
end
