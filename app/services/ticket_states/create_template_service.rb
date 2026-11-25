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

      remap_states_by_phase(tickets, @team.effective_states.first&.ticket_state_set)
    end

    def transfer_out_team(tickets)
      remap_states_by_phase(tickets, TicketStateSet.find_by(id: TicketAttributes::STATE_KANBAN))
    end

    private

    def remap_states_by_phase(tickets, target_set)
      tickets = tickets.all
      return if target_set.nil? || tickets.empty?

      TicketAttributes::STATE_PHASES.each do |phase|
        target_state = target_set.entry_state(phase)
        next unless target_state

        tickets.joins(:ticket_state)
               .where(ticket_states: { phase: })
               .update_all(state_id: target_state.id)
      end
    end
  end
end
