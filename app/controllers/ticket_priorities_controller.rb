# frozen_string_literal: true

class TicketPrioritiesController < ApplicationController
  before_action :authenticate_user!
  before_action :find_team
  before_action :authorize_team_admin!
  before_action { @sidebar_tab = 'settings' }

  def index
    load_priority_settings
  end

  def create
    ActiveRecord::Base.transaction do
      preset = params[:priority_preset].to_i

      if TicketAttributes::PRIORITY_PRESETS.include?(preset)
        @team.update!(priority_preset: preset)
      elsif preset == TicketAttributes::PRIORITY_CUSTOM
        save_custom_priorities!
        @team.update!(priority_preset: TicketAttributes::PRIORITY_CUSTOM)
      else
        raise ArgumentError, t('teams.settings.ticket_priority.invalid_preset')
      end
    end

    redirect_to team_ticket_priority_list_path(team_path), notice: t('teams.settings.ticket_priority.updated')
  rescue ActiveRecord::RecordInvalid => e
    redirect_to team_ticket_priority_list_path(team_path),
                alert: e.record.errors.full_messages.to_sentence.presence || t('teams.settings.ticket_priority.save_failed')
  rescue ArgumentError => e
    redirect_to team_ticket_priority_list_path(team_path), alert: e.message
  end

  private

  def find_team
    @team = Team.find_by(complete_path: params[:namespace]) || Team.find_by(path: params[:namespace])
    render_404 unless @team
  end

  def authorize_team_admin!
    member = @team.member(current_user)
    return if member&.active? && TeamRole::ADMIN_IDENTS.include?(member.team_role&.ident)
    return if current_user&.super_admin?

    render_403
  end

  def load_priority_settings
    @sub = 'ticket_priorities'
    @preset_options = priority_preset_options
    @custom_priorities = custom_priority_rows
  end

  def priority_preset_options
    [
      {
        value: TicketAttributes::PRIORITY_SEVERITY,
        key: :severity,
        priorities: TicketPriority.for_preset(TicketAttributes::PRIORITY_SEVERITY)
      },
      {
        value: TicketAttributes::PRIORITY_P_LEVEL,
        key: :p_level,
        priorities: TicketPriority.for_preset(TicketAttributes::PRIORITY_P_LEVEL)
      },
      {
        value: TicketAttributes::PRIORITY_URGENCY,
        key: :urgency,
        priorities: TicketPriority.for_preset(TicketAttributes::PRIORITY_URGENCY)
      }
    ]
  end

  def custom_priority_rows
    rows = @team.ticket_priorities.where(preset: TicketAttributes::PRIORITY_CUSTOM).order(:level).to_a
    return rows if rows.present?

    @team.effective_priorities.map.with_index do |priority, index|
      TicketPriority.new(
        level: index,
        serial: index,
        name: priority.display_name,
        color: priority.color,
        icon: priority.icon
      )
    end
  end

  def save_custom_priorities!
    rows = custom_priority_params.values
                                 .map(&:with_indifferent_access)
                                 .select { |attrs| attrs[:name].to_s.strip.present? }
    raise ArgumentError, t('teams.settings.ticket_priority.at_least_one') if rows.blank?

    @team.ticket_priorities.where(preset: TicketAttributes::PRIORITY_CUSTOM).delete_all

    rows.each_with_index do |attrs, index|
      name = attrs[:name].to_s.strip
      color = attrs[:color].to_s.strip.presence || '#8C92A4'

      raise ArgumentError, t('teams.settings.ticket_priority.name_required') if name.blank?
      raise ArgumentError, t('teams.settings.ticket_priority.color_invalid') unless color.match?(/\A#[0-9a-fA-F]{6}\z/)

      @team.ticket_priorities.create!(
        level: index,
        preset: TicketAttributes::PRIORITY_CUSTOM,
        name:,
        name_i18n_key: nil,
        color:,
        icon: attrs[:icon].presence || "priority-custom-#{index}",
        serial: index,
        is_system: false
      )
    end
  end

  def custom_priority_params
    return {} unless params[:priorities].respond_to?(:permit!)

    params[:priorities].permit!.to_h
  end

  def team_path
    @team.complete_path.presence || @team.path
  end
end
