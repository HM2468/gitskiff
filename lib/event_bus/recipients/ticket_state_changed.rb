# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketStateChanged < Base
      def call
        ticket = subject
        users = []
        users << ticket.author
        users << ticket.assignee if ticket.assignee
        users += ticket.ticket_collaborators.map(&:user)
        filter(users)
      end
    end
  end
end
