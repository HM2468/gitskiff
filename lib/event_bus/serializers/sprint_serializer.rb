# frozen_string_literal: true

module EventBus
  module Serializers
    class SprintSerializer < Base
      private

      def build_subject
        Entities::SprintEntity.build(event.subject)
      end
    end
  end
end
