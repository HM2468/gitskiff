# frozen_string_literal: true

module TicketPriorities
  class SettingsService < Service::TeamBase
    SYSTEM_PRESETS = [
      { value: TicketAttributes::PRIORITY_SEVERITY, name: 'Severity' },
      { value: TicketAttributes::PRIORITY_P_LEVEL,  name: 'P Level' },
      { value: TicketAttributes::PRIORITY_URGENCY,  name: 'Urgency' }
    ].freeze

    def index_payload
      {
        sub: 'ticket_priorities',
        preset_options:,
        custom_preset_options:,
        custom_priorities: new_custom_priority_rows
      }
    end

    def create!
      ActiveRecord::Base.transaction do
        preset = params[:priority_preset].to_i

        if TicketAttributes::PRIORITY_PRESETS.include?(preset)
          team.update!(priority_preset: preset)
        elsif new_custom_preset?(preset) || custom_priority_params.present?
          save_custom_priorities!(preset, select_after_save: true)
        elsif custom_preset?(preset)
          team.update!(priority_preset: preset)
        else
          raise ArgumentError, I18n.t('teams.settings.ticket_priority.invalid_preset')
        end
      end
    end

    def update!(preset_id)
      preset = preset_id.to_i
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if TicketAttributes::PRIORITY_PRESETS.include?(preset)
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.not_found') unless custom_preset?(preset)
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if team.ticket_priorities.where(preset:, is_system: true).exists?

      ActiveRecord::Base.transaction do
        save_custom_priorities!(preset, select_after_save: false)
      end
    end

    def destroy!(preset_id)
      preset = preset_id.to_i
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if TicketAttributes::PRIORITY_PRESETS.include?(preset)

      ActiveRecord::Base.transaction do
        priorities = team.ticket_priorities.where(preset:)
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.not_found') unless priorities.exists?
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_system') if priorities.where(is_system: true).exists?
        raise ArgumentError, I18n.t('teams.settings.ticket_priority.cannot_delete_in_use') if preset_in_use?(preset)

        priorities.delete_all
      end
    end

    private

    def preset_options
      SYSTEM_PRESETS.map do |preset|
        priorities = TicketPriority.for_preset(preset[:value])
        preset.merge(
          name: priorities.first&.preset_name.presence || preset[:name],
          priorities:
        )
      end
    end

    def custom_preset_options
      custom_priorities_by_preset.map do |preset, priorities|
        {
          preset:,
          preset_name: priorities.first&.preset_name.presence || I18n.t('ticket_priority_presets.custom'),
          priorities:,
          selected: team.priority_preset == preset,
          deletable: !preset_in_use?(preset)
        }
      end
    end

    def custom_preset?(preset)
      team.ticket_priorities.where(preset:).exists?
    end

    def preset_in_use?(preset)
      Team.where(priority_preset: preset).exists?
    end

    def new_custom_preset?(preset)
      preset == TicketAttributes::PRIORITY_CUSTOM
    end

    def custom_priorities_by_preset
      @custom_priorities_by_preset ||= team.ticket_priorities
                                          .where.not(preset: TicketAttributes::PRIORITY_PRESETS)
                                          .order(:preset, :level)
                                          .to_a
                                          .group_by(&:preset)
    end

    def new_custom_priority_rows
      team.effective_priorities.map.with_index do |priority, index|
        TicketPriority.new(
          level: index,
          serial: index,
          name: priority.display_name,
          color: priority.color,
          icon: priority.icon,
          preset_name: I18n.t('ticket_priority_presets.custom')
        )
      end
    end

    def save_custom_priorities!(submitted_preset, select_after_save:)
      preset_name = custom_preset_name
      rows = custom_priority_params.values
                                   .map(&:with_indifferent_access)
                                   .select { |attrs| attrs[:name].to_s.strip.present? }
      raise ArgumentError, I18n.t('teams.settings.ticket_priority.preset_name_required') if preset_name.blank?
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
          preset_name:,
          name:,
          name_i18n_key: nil,
          color:,
          icon: attrs[:icon].presence || "priority-custom-#{index}",
          serial: index,
          is_system: false
        )
      end

      team.update!(priority_preset: preset) if select_after_save
    end

    def custom_preset_for_save(submitted_preset)
      return submitted_preset if submitted_preset.present? && submitted_preset != TicketAttributes::PRIORITY_CUSTOM

      lock_preset_sequence!
      TicketPriority.maximum(:preset).to_i + 1
    end

    def custom_preset_name
      params[:preset_name].to_s.strip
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
