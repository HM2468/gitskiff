# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketCreated < Base
      def call
        ticket = subject
        users = []
        users << ticket.assignee if ticket.assignee
        filter(users)
      end
    end
  end
end
