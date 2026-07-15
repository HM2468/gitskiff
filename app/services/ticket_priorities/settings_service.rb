# frozen_string_literal: true

module TicketPriorities
  class SettingsService < Service::TeamBase
    SYSTEM_PRESETS = [
      { value: TicketAttributes::PRIORITY_SEVERITY, key: :severity },
      { value: TicketAttributes::PRIORITY_P_LEVEL,  key: :p_level },
      { value: TicketAttributes::PRIORITY_URGENCY,  key: :urgency }
    ].freeze

    def index_payload
      custom_preset = team_custom_preset

      {
        sub: 'ticket_priorities',
        preset_options:,
        custom_priorities: custom_priority_rows(custom_preset),
        custom_preset_value: custom_preset || TicketAttributes::PRIORITY_CUSTOM,
        custom_preset_exists: custom_preset.present?,
        custom_selected: custom_preset.present? && team.priority_preset == custom_preset
      }
    end

    def create!
      ActiveRecord::Base.transaction do
        preset = params[:priority_preset].to_i

        if TicketAttributes::PRIORITY_PRESETS.include?(preset)
          team.update!(priority_preset: preset)
        elsif new_custom_preset?(preset) || custom_priority_params.present?
          save_custom_priorities!(preset)
        elsif custom_preset?(preset)
          team.update!(priority_preset: preset)
        else
          raise ArgumentError, I18n.t('teams.settings.ticket_priority.invalid_preset')
        end
      end
    end

    def destroy!(preset_id)
      preset = preset_id.to_i
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if TicketAttributes::PRIORITY_PRESETS.include?(preset)

      ActiveRecord::Base.transaction do
        priorities = team.ticket_priorities.where(preset:)
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.not_found') unless priorities.exists?
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if priorities.where(is_system: true).exists?

        priorities.delete_all
        team.update!(priority_preset: TicketAttributes::PRIORITY_URGENCY) if team.priority_preset == preset
      end
    end

    private

    def preset_options
      SYSTEM_PRESETS.map do |preset|
        preset.merge(priorities: TicketPriority.for_preset(preset[:value]))
      end
    end

    def team_custom_preset
      @team_custom_preset ||= begin
        current_preset = team.priority_preset
        if !TicketAttributes::PRIORITY_PRESETS.include?(current_preset) &&
           team.ticket_priorities.where(preset: current_preset).exists?
          current_preset
        else
          team.ticket_priorities.where.not(preset: TicketAttributes::PRIORITY_PRESETS).maximum(:preset)
        end
      end
    end

    def custom_preset?(preset)
      team.ticket_priorities.where(preset:).exists?
    end

    def new_custom_preset?(preset)
      preset == TicketAttributes::PRIORITY_CUSTOM
    end

    def custom_priority_rows(custom_preset)
      rows = if custom_preset.present?
               team.ticket_priorities.where(preset: custom_preset).order(:level).to_a
             else
               []
             end
      return rows if rows.present?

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

    def save_custom_priorities!(submitted_preset)
      rows = custom_priority_params.values
                                   .map(&:with_indifferent_access)
                                   .select { |attrs| attrs[:name].to_s.strip.present? }
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.at_least_one') if rows.blank?

      preset = custom_preset_for_save(submitted_preset)
      team.ticket_priorities.where(preset:).delete_all

      rows.each_with_index do |attrs, index|
        name = attrs[:name].to_s.strip
        color = attrs[:color].to_s.strip.presence || '#8C92A4'

        raise ArgumentError, I18n.t('teams.settings.ticket_priority.name_required') if name.blank?
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.color_invalid') unless color.match?(/\A#[0-9a-fA-F]{6}\z/)

        team.ticket_priorities.create!(
          level: index,
          preset:,
          name:,
          name_i18n_key: nil,
          color:,
          icon: attrs[:icon].presence || "priority-custom-#{index}",
          serial: index,
          is_system: false
        )
      end

      team.update!(priority_preset: preset)
    end

    def custom_preset_for_save(submitted_preset)
      return submitted_preset if submitted_preset.present? && submitted_preset != TicketAttributes::PRIORITY_CUSTOM

      lock_preset_sequence!
      TicketPriority.maximum(:preset).to_i + 1
    end

    def lock_preset_sequence!
      ActiveRecord::Base.connection.execute(
        "SELECT pg_advisory_xact_lock(hashtext('ticket_priorities:preset'))"
      )
    end

    def custom_priority_params
      priorities = params[:priorities]
      return {} unless priorities.respond_to?(:permit!)

      priorities.permit!.to_h
    end
  end
end
