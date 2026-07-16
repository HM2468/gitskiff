# frozen_string_literal: true

module TicketPriorities
  class SettingsService < Service::TeamBase
    def index_payload
      reset_schema_cache!

      {
        sub: 'ticket_priorities',
        preset_options: system_set_options,
        custom_preset_options: custom_set_options,
        custom_priorities: new_custom_priority_rows
      }
    end

    def create!
      reset_schema_cache!

      ActiveRecord::Base.transaction do
        if params[:ticket_priority_set_id].present?
          select_set!(params[:ticket_priority_set_id])
        else
          set = create_custom_set!
          team.update!(ticket_priority_set: set)
        end
      end
    end

    def update!(set_id)
      reset_schema_cache!

      set = find_team_custom_set!(set_id)

      ActiveRecord::Base.transaction do
        update_custom_set!(set)
      end
    end

    def destroy!(set_id)
      reset_schema_cache!

      set = find_team_custom_set!(set_id)
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_in_use') if set_in_use?(set)

      set.destroy!
    end

    private

    def reset_schema_cache!
      TicketPrioritySet.reset_column_information
      TicketPriority.reset_column_information
      Team.reset_column_information
    end

    def system_set_options
      TicketPrioritySet.system.includes(:ticket_priorities).map do |set|
        set_option(set)
      end
    end

    def custom_set_options
      team.ticket_priority_sets.custom.includes(:ticket_priorities).map do |set|
        set_option(set).merge(deletable: !set_in_use?(set))
      end
    end

    def set_option(set)
      {
        id: set.id,
        name: set.name,
        priorities: set.ticket_priorities,
        selected: team.ticket_priority_set_id == set.id
      }
    end

    def select_set!(set_id)
      set = find_selectable_set!(set_id)
      team.update!(ticket_priority_set: set)
    end

    def find_selectable_set!(set_id)
      TicketPrioritySet.where(team_id: nil).or(TicketPrioritySet.where(team_id: team.id)).find(set_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.invalid_preset')
    end

    def find_team_custom_set!(set_id)
      team.ticket_priority_sets.custom.find(set_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.not_found')
    end

    def set_in_use?(set)
      Team.where(ticket_priority_set_id: set.id).exists?
    end

    def new_custom_priority_rows
      team.effective_priorities.map.with_index do |priority, index|
        TicketPriority.new(
          level: index,
          serial: index,
          name: priority.display_name,
          color: priority.color,
          icon: priority.icon
        )
      end
    end

    def create_custom_set!
      preset_name = custom_preset_name
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.preset_name_required') if preset_name.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.preset_name_taken') if preset_name_taken?(preset_name)

      set = team.ticket_priority_sets.create!(
        name: preset_name,
        preset_key: TicketPrioritySet::CUSTOM_KEY,
        is_system: false,
        serial: next_custom_serial
      )
      replace_priorities!(set)
      set
    end

    def update_custom_set!(set)
      preset_name = custom_preset_name
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.preset_name_required') if preset_name.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.preset_name_taken') if preset_name_taken?(preset_name, excluding: set)

      set.update!(name: preset_name)
      replace_priorities!(set)
      set
    end

    def replace_priorities!(set)
      rows = custom_priority_rows
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.at_least_one') if rows.blank?

      set.ticket_priorities.delete_all
      rows.each_with_index do |attrs, index|
        name = attrs[:name].to_s.strip
        color = attrs[:color].to_s.strip.presence || '#8C92A4'

        raise ArgumentError, I18n.t('teams.settings.ticket_priority.name_required') if name.blank?
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.color_invalid') unless color.match?(/\A#[0-9a-fA-F]{6}\z/)

        set.ticket_priorities.create!(
          level: index,
          name:,
          name_i18n_key: nil,
          color:,
          icon: attrs[:icon].presence || "priority-custom-#{index}",
          serial: index,
          is_system: false
        )
      end
    end

    def next_custom_serial
      team.ticket_priority_sets.maximum(:serial).to_i + 1
    end

    def custom_preset_name
      params[:preset_name].to_s.strip
    end

    def preset_name_taken?(preset_name, excluding: nil)
      scope = team.ticket_priority_sets.where(name: preset_name)
      scope = scope.where.not(id: excluding.id) if excluding
      scope.exists?
    end

    def custom_priority_rows
      priorities = params[:priorities]
      return [] unless priorities.respond_to?(:permit!)

      priorities.permit!.to_h.values
                .map(&:with_indifferent_access)
                .select { |attrs| attrs[:name].to_s.strip.present? }
    end
  end
end
