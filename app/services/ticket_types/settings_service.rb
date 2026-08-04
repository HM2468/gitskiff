# frozen_string_literal: true

module TicketTypes
  class SettingsService < Service::TeamBase
    def index_payload
      reset_schema_cache!

      {
        sub: 'ticket_types',
        type_options: type_options
      }
    end

    def update!(type_id)
      reset_schema_cache!

      set = find_selectable_type!(type_id)
      set.update!(visible: params[:visible].to_s == '1')
    end

    private

    def reset_schema_cache!
      TicketFieldSet.reset_column_information
    end

    def type_options
      selectable_types.map do |set|
        {
          id: set.id,
          name: set.display_name,
          color: set.color,
          fields: set.ticket_fields.order(:sort, :id),
          selected: set.visible?
        }
      end
    end

    # repo_issue is an internal type driven by the repo Issue feature, not a
    # type teams pick from when creating a ticket, so it never surfaces here.
    def selectable_types
      TicketFieldSet.where(team_id: nil, is_system: true)
                    .where.not(ticket_type: TicketFieldSet::TICKET_TYPE_REPO_ISSUE)
                    .includes(:ticket_fields)
                    .order(:serial)
    end

    def find_selectable_type!(type_id)
      selectable_types.find(type_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_type.invalid_type')
    end
  end
end
