module Teams
  class SetupDefaultsService
    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        ticket_priority_set_id: TicketPrioritySet.find_by!(preset_key: 'urgency', team_id: nil).id,
        state_preset:           TicketAttributes::STATE_KANBAN
      )
    end
  end
end
