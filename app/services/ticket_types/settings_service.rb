# frozen_string_literal: true

module TicketTypes
  class SettingsService < Service::TeamBase
    DEFAULT_COLOR = '#8C92A4'
    CORE_FIELD_COUNT = 2

    def index_payload
      reset_schema_cache!

      {
        sub: 'ticket_types',
        type_options:,
        custom_type_options:,
        value_types: TicketField::VALUE_TYPES,
        state_set_options:
      }
    end

    def update!(type_id)
      reset_schema_cache!

      set = find_team_type!(type_id)
      # A custom type that already has tickets is immutable: its definition
      # backs stored field values, so edits are rejected at the API level.
      # The ident key is the exception — a label on the type, not part of the
      # stored definition — so an edit that only changes the key goes through.
      if !set.is_system? && type_in_use?(set)
        return set.update!(ident_key: params[:ident_key]) if ident_key_only_edit?(set)

        raise ArgumentError, I18n.t('teams.settings.ticket_type.cannot_edit_in_use')
      end

      attrs = {}
      attrs[:visible] = params[:visible].to_s == '1' if params.key?(:visible)

      state_set_id = params[:ticket_state_set_id].presence
      if state_set_id
        unless team.active_state_sets.exists?(id: state_set_id)
          raise ArgumentError, I18n.t('teams.settings.ticket_type.state_set_invalid')
        end
        attrs[:ticket_state_set_id] = state_set_id
      end

      apply_custom_type_attrs!(set, attrs)

      sync_fields!(set) if params[:fields].present?

      set.update!(attrs)
    end

    def create!
      reset_schema_cache!

      ActiveRecord::Base.transaction do
        create_custom_type!
      end
    end

    def destroy!(type_id)
      reset_schema_cache!

      set = find_team_custom_type!(type_id)
      raise ArgumentError, I18n.t('teams.settings.ticket_type.cannot_delete_in_use') if type_in_use?(set)

      set.destroy!
    end

    private

    def reset_schema_cache!
      TicketType.reset_column_information
      TicketField.reset_column_information
    end

    def type_options
      selectable_types.map do |set|
        {
          id: set.id,
          name: set.display_name,
          color: set.color,
          icon: set.icon,
          ident_key: set.ident_key,
          fields: set.ticket_fields.order(:sort, :id),
          selected: set.visible?,
          ticket_state_set_id: set.ticket_state_set_id,
          ticket_state_set_name: set.ticket_state_set&.display_name
        }
      end
    end

    def custom_type_options
      team.ticket_types.where(is_system: false).order(:serial, :id).includes(:ticket_fields).map do |set|
        {
          id: set.id,
          name: set.display_name,
          color: set.color,
          icon: set.icon,
          ident_key: set.ident_key,
          fields: set.ticket_fields.order(:sort, :id),
          selected: set.visible?,
          ticket_state_set_id: set.ticket_state_set_id,
          ticket_state_set_name: set.ticket_state_set&.display_name
        }
      end
    end

    # Team-owned system type copies (post-migration); falls back to the global
    # templates for teams that do not own copies yet.
    def selectable_types
      scope = team.ticket_types.where(is_system: true)
      if scope.none?
        scope = TicketType.where(team_id: nil, is_system: true).where.not(type_name: TicketType::TICKET_TYPE_REPO_ISSUE)
      end
      scope.includes(:ticket_fields, :ticket_state_set).order(:serial)
    end

    # System type copies and custom types are both team.ticket_types rows.
    def find_team_type!(type_id)
      team.ticket_types.find(type_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_type.not_found')
    end

    def find_team_custom_type!(type_id)
      team.ticket_types.where(is_system: false).find(type_id)
    rescue ActiveRecord::RecordNotFound
      raise ArgumentError, I18n.t('teams.settings.ticket_type.not_found')
    end

    def type_in_use?(set)
      Ticket.where(field_set_id: set.id).exists?
    end

    # The edit dialog resubmits every attribute, so "only the key changed"
    # means the structural ones (visibility, state preset, name, color,
    # fields) still match the stored definition.
    def ident_key_only_edit?(set)
      return false unless params[:ident_key].present?
      return false if params.key?(:visible) && (params[:visible].to_s == '1') != set.visible?
      return false if params[:ticket_state_set_id].present? && params[:ticket_state_set_id].to_s != set.ticket_state_set_id.to_s
      return false if params.key?(:type_name) && params[:type_name].to_s.strip != set.name.to_s
      # The color input hands back lowercase hex; the stored value may be uppercase
      return false if params.key?(:color) && !params[:color].to_s.strip.casecmp?(set.color.to_s)
      return false if params[:fields].present? && !fields_unchanged?(set)

      true
    end

    # True when the submitted rows are exactly the stored custom fields with
    # the same name and value type — no row without an id (a new field),
    # none missing (a deletion).
    def fields_unchanged?(set)
      rows = field_rows
      return false if rows.any? { |attrs| attrs[:id].blank? }

      stored = set.ticket_fields.where(is_system: false).index_by(&:id)
      submitted_ids = rows.filter_map { |attrs| attrs[:id].to_i }
      return false unless submitted_ids.sort == stored.keys.sort

      rows.all? do |attrs|
        field = stored[attrs[:id].to_i]
        field && field.name == attrs[:name].to_s.strip && field.value_type == attrs[:value_type].to_s.strip
      end
    end

    def create_custom_type!
      name = custom_type_name
      raise ArgumentError, I18n.t('teams.settings.ticket_type.name_required') if name.blank?
      raise ArgumentError, I18n.t('teams.settings.ticket_type.name_taken') if name_taken?(name)

      color = params[:color].to_s.strip.presence || DEFAULT_COLOR
      raise ArgumentError, I18n.t('teams.settings.ticket_type.color_invalid') unless color.match?(Gitskiff::Regex::HEX_RGB_COLOR)

      set = team.ticket_types.create!(
        name:,
        is_system: false,
        type_name: generate_ticket_type_key(name),
        color:,
        ident_key: params[:ident_key],
        visible: true,
        ticket_state_set_id: default_state_set_id,
        ticket_priority_set_id: default_priority_set_id
      )
      create_fields!(set)
      set
    end

    def generate_ticket_type_key(name)
      base = name.to_s.parameterize.underscore.presence || 'custom'
      candidate = base
      suffix = 1

      while TicketType.where(team_id: team.id, type_name: candidate).exists?
        suffix += 1
        candidate = "#{base}_#{suffix}"
      end

      candidate
    end

    def state_set_options
      team.active_state_sets.map { |set| { id: set.id, name: set.display_name } }
    end

    def default_state_set_id
      requested_state_set_id || team.ticket_state_set_id || TicketStateSet.find_by(id: TicketAttributes::STATE_KANBAN)&.id
    end

    def requested_state_set_id
      set_id = params[:ticket_state_set_id].presence
      return unless set_id

      team.active_state_sets.exists?(id: set_id) ? set_id : nil
    end

    def default_priority_set_id
      team.ticket_priority_set_id ||
        TicketPrioritySet.find_by(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil)&.id
    end

    def create_fields!(set)
      ensure_core_fields!(set)

      custom_field_rows.each_with_index do |attrs, index|
        field_name = attrs[:name].to_s.strip
        value_type = attrs[:value_type].to_s.strip

        raise ArgumentError, I18n.t('teams.settings.ticket_type.field_name_required') if field_name.blank?
        unless TicketField::VALUE_TYPES.include?(value_type)
          raise ArgumentError, I18n.t('teams.settings.ticket_type.field_value_type_invalid')
        end

        set.ticket_fields.create!(
          name: field_name,
          value_type:,
          is_system: false,
          sort: index + CORE_FIELD_COUNT
        )
      end
    end

    # Id-based field sync for the edit dialog: rows carrying an existing
    # field's id update that field in place, rows without an id create new
    # custom fields, custom fields absent from the payload are destroyed.
    # The UI is unrestricted — invalid operations (deleting a system field,
    # changing a system field's type, touching the core title/description
    # pair) are rejected here so the caller can surface the message to the
    # user.
    def sync_fields!(set)
      ensure_core_fields!(set)

      rows = field_rows
      submitted_ids = rows.filter_map { |attrs| attrs[:id].presence&.to_i }
      by_id = set.ticket_fields.where(id: submitted_ids).index_by(&:id)

      # Title / description never appear in the dialog; submitting their ids
      # is an attempt to edit them through the back door.
      core_ids = set.ticket_fields.where(field_key: [ Ticket::TITLE_FIELD_KEY, Ticket::DESCRIPTION_FIELD_KEY ]).ids
      if (submitted_ids & core_ids).any?
        raise ArgumentError, I18n.t('teams.settings.ticket_type.core_field_locked')
      end

      deleted_system = set.ticket_fields.where(is_system: true).where.not(id: submitted_ids + core_ids)
      if deleted_system.exists?
        raise ArgumentError, I18n.t('teams.settings.ticket_type.system_field_undeletable',
                                    names: deleted_system.map(&:display_name).join(', '))
      end

      # Custom fields removed from the dialog — destroy before the create
      # loop so freshly created rows (no id in the payload) are not swept.
      set.ticket_fields.where(is_system: false).where.not(id: submitted_ids).destroy_all

      rows.each_with_index do |attrs, index|
        field_name = attrs[:name].to_s.strip
        value_type = attrs[:value_type].to_s.strip

        # Rows left completely blank in the dialog are treated as not added
        next if field_name.blank? && attrs[:id].blank?

        raise ArgumentError, I18n.t('teams.settings.ticket_type.field_name_required') if field_name.blank?
        unless TicketField::VALUE_TYPES.include?(value_type)
          raise ArgumentError, I18n.t('teams.settings.ticket_type.field_value_type_invalid')
        end

        if (field = by_id[attrs[:id].presence&.to_i])
          unless field.update(name: field_name, value_type:)
            raise ArgumentError, field.errors.full_messages.to_sentence
          end
        else
          set.ticket_fields.create!(
            name: field_name,
            value_type:,
            is_system: false,
            sort: index + CORE_FIELD_COUNT
          )
        end
      end
    end

    # Every ticket type (custom ones included) carries the field-backed
    # title / description attributes. They are stamped automatically — the
    # dialog explicitly tells users not to add them by hand.
    def ensure_core_fields!(set)
      [
        [ Ticket::TITLE_FIELD_KEY, 'text', "fields.#{Ticket::TITLE_FIELD_KEY.delete_prefix('cf_')}" ],
        [ Ticket::DESCRIPTION_FIELD_KEY, 'textarea', "fields.#{Ticket::DESCRIPTION_FIELD_KEY.delete_prefix('cf_')}" ]
      ].each_with_index do |(key, value_type, i18n_key), index|
        next if set.ticket_fields.exists?(field_key: key)

        set.ticket_fields.create!(
          field_key: key,
          value_type:,
          name_i18n_key: i18n_key,
          is_system: true,
          sort: index
        )
      end
    end

    def custom_type_name
      params[:type_name].to_s.strip
    end

    # Editable name / color / ident key attributes, applied to both custom
    # types and system type copies. System type names are i18n-backed and
    # locked; the key is editable for every type.
    def apply_custom_type_attrs!(set, attrs)
      if params.key?(:type_name)
        raise ArgumentError, I18n.t('teams.settings.ticket_type.system_name_locked') if set.is_system?

        name = custom_type_name
        raise ArgumentError, I18n.t('teams.settings.ticket_type.name_required') if name.blank?
        raise ArgumentError, I18n.t('teams.settings.ticket_type.name_taken') if name != set.name && name_taken?(name)

        attrs[:name] = name
      end

      attrs[:ident_key] = params[:ident_key] if params.key?(:ident_key)

      if params.key?(:color)
        color = params[:color].to_s.strip
        raise ArgumentError, I18n.t('teams.settings.ticket_type.color_invalid') unless color.match?(Gitskiff::Regex::HEX_RGB_COLOR)

        attrs[:color] = color
      end
    end

    def name_taken?(name)
      team.ticket_types.where(name:).exists?
    end

    # Raw submitted field rows (id / name / value_type), unfiltered
    def field_rows
      fields = params[:fields]
      return [] unless fields.respond_to?(:permit!)

      fields.permit!.to_h.values.map(&:with_indifferent_access)
    end

    def custom_field_rows
      field_rows.select { |attrs| attrs[:name].to_s.strip.present? }
    end
  end
end
