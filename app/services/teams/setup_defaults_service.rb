module Teams
  class SetupDefaultsService
    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        priority_preset: Ticktable::PRIORITY_URGENCY,
        state_preset:    Ticktable::STATE_KANBAN
      )
    end
  end
end
