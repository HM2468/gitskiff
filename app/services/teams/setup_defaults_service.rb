module Teams
  class SetupDefaultsService
    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        ticket_priority_set_id: TicketPrioritySet.find_by!(name_i18n_key: TicketPrioritySet::URGENCY_I18N_KEY, team_id: nil).id,
        ticket_state_set_id:    TicketAttributes::STATE_KANBAN
      )
    end
  end
end
