module Teams
  class SetupDefaultsService
    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        priority_preset: TicketAttributes::PRIORITY_URGENCY,
        state_preset:    TicketAttributes::STATE_KANBAN
      )
    end
  end
end
