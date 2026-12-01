module Teams
  class SetupDefaultsService
    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        ticket_priority_set_id: default_priority_set_id,
        ticket_state_set_id:    default_state_set_id
      )
      copy_system_ticket_types!
    end

    private

    # Preserve an already-seeded team-owned state set: seed_ticket_state_sets
    # (Team after_create) re-points the column at the team's own Kanban copy,
    # and this service runs again from Teams::AfterCreateService, so only fall
    # back to the global template when nothing valid is set yet.
    def default_state_set_id
      return @team.ticket_state_set_id if @team.ticket_state_sets.exists?(id: @team.ticket_state_set_id)

      TicketAttributes::STATE_KANBAN
    end

    def default_priority_set_id
      @team.ticket_priority_set_id ||
        TicketPrioritySet.find_by!(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil).id
    end

    # Give the team its own copy of the system ticket types (with their
    # fields), bound to the team's effective state/priority sets. The
    # personal-repo issue type is not copied. Idempotent: teams that already
    # own system copies are left untouched.
    def copy_system_ticket_types!
      return if @team.ticket_types.where(is_system: true).exists?

      TicketType.where(team_id: nil, is_system: true).where.not(type_name: TicketType::TICKET_TYPE_REPO_ISSUE)
                .includes(:ticket_fields).find_each do |template|
        copy = @team.ticket_types.create!(
          type_name: template.type_name,
          name: template.name,
          name_i18n_key: template.name_i18n_key,
          color: template.color,
          icon: template.icon,
          serial: template.serial,
          visible: template.visible,
          is_system: true,
          ident_prefix: template.ident_prefix,
          ident_key: template.ident_key,
          ticket_state_set_id: @team.ticket_state_set_id,
          ticket_priority_set_id: @team.ticket_priority_set_id
        )

        template.ticket_fields.each do |field|
          copy.ticket_fields.create!(
            field_key: field.field_key,
            value_type: field.value_type,
            name: field.name,
            name_i18n_key: field.name_i18n_key,
            options: field.options,
            placeholder: field.placeholder,
            default_value: field.default_value,
            is_system: field.is_system?,
            is_hidden: field.is_hidden?,
            is_required: field.is_required?,
            sortable: field.sortable?,
            searchable: field.searchable?,
            display_width: field.display_width,
            sort: field.sort
          )
        end
      end
    end
  end
end
