module TicketStates
  class CreateTemplateService
    def initialize(team)
      @team = team
    end

    def create_type_states_template
      ::Teams::SetupDefaultsService.new(@team).call
    end

    def transfer_to_team(tickets)
      return if @team.blank?

      remap_states_by_phase(tickets, @team.effective_states)
    end

    def transfer_out_team(tickets)
      remap_states_by_phase(tickets, ::TicketState.for_set(::TicketAttributes::STATE_KANBAN))
    end

    private

    def remap_states_by_phase(tickets, target_states)
      tickets = tickets.all
      return if tickets.empty?

      target_states.index_by(&:phase).each do |phase, target_state|
        tickets.joins(:ticket_state)
               .where(ticket_states: { phase: })
               .update_all(state_id: target_state.id)
      end
    end
  end
end
