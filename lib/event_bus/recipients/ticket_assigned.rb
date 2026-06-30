# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketAssigned < Base
      def call
        ticket = subject
        users = []
        users << ticket.assignee
        users << ticket.author
        filter(users)
      end
    end
  end
end
