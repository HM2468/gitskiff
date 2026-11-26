# frozen_string_literal: true

module Tickets
  # Builds the filter choices for the team ticket dashboard. Priority and
  # state values come from every set bound to a ticket type currently used by
  # this team, rather than from one team-level default set.
  class DashboardFilterOptionsService < Service::TeamBase
    include PersonalRepoSupport

    def call
      types = relevant_ticket_types

      {
        ticket_types: type_options(types),
        members: member_options,
        priority_sets: priority_set_options(types),
        state_sets: state_set_options(types)
      }
    end

    private

    def relevant_ticket_types
      ids = personal_repo? ? ticket_type_scope.pluck(:id) : team.ticket_types.pluck(:id)
      ids.concat(ticket_scope.where.not(field_set_id: nil).distinct.pluck(:field_set_id))
      TicketType.where(id: ids.uniq)
    end

    def member_options
      member_users.map do |user|
        { id: user.id, user:, label: user.name.presence || user.username }
      end.sort_by { |item| item[:label].downcase }
    end

    def type_options(types)
      types.order(:serial, :id).map do |type|
        { id: type.id, label: type.display_name, color: type.color, icon: type.icon.presence }
      end
    end

    def priority_set_options(types)
      set_ids = types.distinct.pluck(:ticket_priority_set_id).compact
      TicketPrioritySet.where(id: set_ids).includes(:ticket_priorities).map do |set|
        {
          id: set.id,
          label: set.display_name,
          values: set.ticket_priorities.sort_by(&:level).map do |priority|
            {
              value: "#{set.id}:#{priority.level}",
              label: priority.display_name,
              color: priority.color
            }
          end
        }
      end.sort_by { |set| set[:label].to_s.downcase }
    end

    def state_set_options(types)
      set_ids = types.distinct.pluck(:ticket_state_set_id).compact
      TicketStateSet.where(id: set_ids).includes(:ticket_states).map do |set|
        {
          id: set.id,
          label: set.display_name,
          values: set.ticket_states.sort_by { |state| [ state.serial || 0, state.id ] }.map do |state|
            # phase lets a list that holds one kind of phase (the planning
            # backlog: unfinished tickets only) offer just those states
            { value: state.id.to_s, label: state.display_title, color: state.color, phase: state.phase }
          end
        }
      end.sort_by { |set| set[:label].to_s.downcase }
    end
  end
end
