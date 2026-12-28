# frozen_string_literal: true

module EventBus
  module Serializers
    class TicketSerializer < Base
      private

      def build_subject
        Entities::TicketEntity.build(event.subject)
      end
    end
  end
end
