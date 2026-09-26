# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketAssigned < Base
      private

      def collect
        add(subject.assignee, 'assignee')
        add(subject.author, 'author')
      end
    end
  end
end
