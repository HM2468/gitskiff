# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketStateChanged < Base
      private

      def collect
        add(subject.assignee, 'assignee')
        add(subject.author, 'author')
        add(subject.ticket_collaborators.map(&:user), 'collaborator')
      end
    end
  end
end
