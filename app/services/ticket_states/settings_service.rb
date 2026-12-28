# frozen_string_literal: true

module TicketStates
  class SettingsService < Service::TeamBase
    DEFAULT_COLOR = '#8C92A4'
    DEFAULT_ICON  = 'state-open'

    class RowError < ArgumentError
      attr_reader :row

      def initialize(message, row)
        super(message)
        @row = row
      end
    end

    def index_payload
      reset_schema_cache!

      {
        sub: 'ticket_states',
        preset_options: system_set_options,
        custom_preset_options: custom_set_options,
        custom_states: new_custom_state_rows,
        phases: TicketAttributes::STATE_PHASES
      }
    end

    def toggle!(set_id)
      reset_schema_cache!

      template = find_system_set!(set_id)
      enabled = params[:enabled].to_s == '1'

      copy = system_copy_for(template)
      return copy.update!(enabled:) if copy

      # Legacy team without its own copy yet: stamp one (states included),
      # same as Team#seed_ticket_state_sets.
      ActiveRecord::Base.transaction do
        copy = team.ticket_state_sets.create!(
          name_i18n_key: template.name_i18n_key,
          is_system: true,
          enabled:
        )
        template.ticket_states.each do |state|
          copy.ticket_states.create!(
            title: state.title,
            title_i18n_key: state.title_i18n_key,
            phase: state.phase,
            color: state.color,
            icon: state.icon,
            serial: state.serial,
            state_to_any: state.state_to_any,
            is_system: true
          )
        end
      end
    end

    def create!
      reset_schema_cache!

      ActiveRecord::Base.transaction do
        create_custom_set!
      end
    end

    def update!(set_id)
      reset_schema_cache!

      set = find_team_custom_set!(set_id)

      set.with_lock do
        update_custom_set!(set)
      end
    end

    def destroy!(set_id)
      reset_schema_cache!

      set = find_team_custom_set!(set_id)
      set.with_lock do
        raise ArgumentError, I18n.t('teams.settings.ticket_state.cannot_delete_in_use') if set_in_use?(set)

        ensure_states_unused!(set.ticket_state_ids)
        set.destroy!
      end
    end

    private

    def reset_schema_cache!
      TicketStateSet.reset_column_information
      TicketState.reset_column_information
      Team.reset_column_information
    end

    # System presets are listed from the global templates, but their enabled /
    # default state is resolved against the team's own copies — each team
    # toggles its copy independently.
    def system_set_options
      copies = team.ticket_state_sets.system_copies.index_by(&:name_i18n_key)
      TicketStateSet.system.includes(:ticket_states).map do |set|
        copy = copies[set.name_i18n_key]
        set_option(set).merge(
          selected: copy&.enabled?,
          default: copy.present? && team.ticket_state_set_id == copy.id
        )
      end
    end

    def custom_set_options
      team.ticket_state_sets.custom.includes(:ticket_states).map do |set|
        set_option(set).merge(deletable: !set_in_use?(set))
      end
    end

    def set_option(set)
      {
        id: set.id,
        name: set.display_name,
        states: set.ticket_states,
        selected: team.state_set_active?(set)
      }
    end

    # The team's own copy of a system preset, if it has one
    def system_copy_for(template)
      team.ticket_state_sets.system_copies.find_by(name_i18n_key: template.name_i18n_key)
    end

    def find_system_set!(set_id)
      TicketStateSet.system.find(set_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_state.invalid_preset')
    end

    def find_team_custom_set!(set_id)
      team.ticket_state_sets.custom.find(set_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_state.not_found')
    end

    # A set stays in use as long as it's the team's default set or a ticket
    # type points at it, since removing it would strand every ticket in those types.
    def set_in_use?(set)
      team.ticket_state_set_id == set.id ||
        TicketType.where(ticket_state_set_id: set.id).exists?
    end

    def new_custom_state_rows
      team.effective_states.map.with_index do |state, index|
        TicketState.new(
          serial: index,
          title: state.display_title,
          phase: state.phase,
          color: state.color,
          icon: state.icon,
          state_to_any: state.state_to_any
        )
      end
    end

    def create_custom_set!
      preset_name = custom_preset_name
      raise ArgumentError, I18n.t('teams.settings.ticket_state.preset_name_required') if preset_name.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_state.preset_name_taken') if preset_name_taken?(preset_name)

      set = team.ticket_state_sets.create!(
        name: preset_name,
        is_system: false
      )
      replace_states!(set)
      set
    end

    def update_custom_set!(set)
      preset_name = custom_preset_name
      raise ArgumentError, I18n.t('teams.settings.ticket_state.preset_name_required') if preset_name.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_state.preset_name_taken') if preset_name_taken?(preset_name, excluding: set)

      set.update!(name: preset_name)
      replace_states!(set)
      set
    end

    def replace_states!(set)
      rows = custom_state_rows
      raise ArgumentError, I18n.t('teams.settings.ticket_state.at_least_one') if rows.blank?

      attrs_list = rows.map { |_, attrs| normalize_state_row(attrs) }
      assert_every_phase_present!(attrs_list)

      existing = set.ticket_states.lock.index_by(&:id)
      ids = rows.filter_map { |_, attrs| attrs[:id].presence }.map { |id| Integer(id.to_s, 10, exception: false) }
      unless ids.uniq == ids && ids.all? { |id| existing.key?(id) }
        raise ArgumentError, I18n.t('teams.settings.ticket_state.invalid_preset')
      end

      rows.each_with_index do |(row, input), index|
        state = input[:id].present? ? existing.delete(input[:id].to_i) : set.ticket_states.build
        attributes = attrs_list[index].merge(serial: index, is_system: false)
        attributes.delete(:icon) if state.persisted? && input[:icon].blank?
        state.assign_attributes(attributes)
        ensure_states_unused!([ state.id ]) if state.persisted? && state.phase_changed?
        state.save!
      rescue ActiveRecord::RecordInvalid => error
        raise RowError.new(error.record.errors.full_messages.to_sentence, row)
      end
      ensure_states_unused!(existing.keys)
      existing.each_value(&:destroy!)
    end

    def ensure_states_unused!(ids)
      return if ids.empty?

      history = OperateLog.where(change_type: 'TicketState')
      return unless Ticket.where(state_id: ids).exists? ||
                    history.where(before_change_id: ids).or(history.where(after_change_id: ids)).exists?

      raise ArgumentError, I18n.t('teams.settings.ticket_state.state_in_use')
    end

    def normalize_state_row(attrs)
      title    = attrs[:title].to_s.strip
      phase    = attrs[:phase].to_s.strip
      color    = attrs[:color].to_s.strip.presence || DEFAULT_COLOR
      icon     = attrs[:icon].to_s.strip.presence || DEFAULT_ICON

      raise ArgumentError, I18n.t('teams.settings.ticket_state.title_required') if title.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_state.color_invalid') unless color.match?(Gitskiff::Regex::HEX_RGB_COLOR)
      unless TicketAttributes::STATE_PHASES.include?(phase)
        raise ArgumentError, I18n.t('teams.settings.ticket_state.phase_invalid')
      end

      {
        title:,
        title_i18n_key: nil,
        phase:,
        color:,
        icon:,
        # Resolved and rejected states are terminal, so they are not freely reachable.
        state_to_any: TicketAttributes::UNFINISHED_PHASES.include?(phase)
      }
    end

    # Ticket#phase_resolved?, PR auto-close and the dashboard counters all resolve a
    # ticket through its state phase, so a set missing any phase would
    # silently break them.
    def assert_every_phase_present!(attrs_list)
      present = attrs_list.map { |attrs| attrs[:phase] }.uniq
      missing = TicketAttributes::STATE_PHASES - present
      return if missing.empty?

      raise ArgumentError, I18n.t(
        'teams.settings.ticket_state.phase_missing',
        phases: missing.map { |c| I18n.t("ticket_phases.#{c}") }.join(', ')
      )
    end

    def custom_preset_name
      params[:preset_name].to_s.strip
    end

    def preset_name_taken?(preset_name, excluding: nil)
      scope = team.ticket_state_sets.where(name: preset_name)
      scope = scope.where.not(id: excluding.id) if excluding
      scope.exists?
    end

    def custom_state_rows
      states = params[:states]
      return [] unless states.respond_to?(:permit!)

      states.permit!.to_h.filter_map do |index, attrs|
        [ index, attrs.with_indifferent_access ] if attrs.respond_to?(:with_indifferent_access)
      end
    end
  end
end
