# frozen_string_literal: true

module EventBus
  module Recipients
    class TicketCollaboratorAdded < Base
      def call
        collaborator_id = event.metadata["collaborator_id"]
        return [] unless collaborator_id

        user = User.find_by(id: collaborator_id)
        filter([ user ])
      end
    end
  end
end
