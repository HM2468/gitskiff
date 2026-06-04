module Teams
  class SetupDefaultsService
    include Ticktable::Constants

    DEFAULT_PRIORITY_PRESET = PRIORITY_URGENCY
    DEFAULT_STATE_PRESET    = STATE_KANBAN

    def initialize(team)
      @team = team
    end

    def call
      @team.update_columns(
        priority_preset: DEFAULT_PRIORITY_PRESET,
        state_preset:    DEFAULT_STATE_PRESET
      )
    end
  end
end
