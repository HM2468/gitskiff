# frozen_string_literal: true

module EventBus
  module Serializers
    class CommentSerializer < Base
      private

      def build_subject
        Entities::CommentEntity.build(event.subject)
      end
    end
  end
end
