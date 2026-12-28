# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketCollaboratorAdded < Base
      private

      def collect
        add(metadata_user('collaborator_id'), 'collaborator')
      end
    end
  end
end
