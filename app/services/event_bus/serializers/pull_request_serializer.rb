# frozen_string_literal: true

module EventBus
  module Serializers
    class PullRequestSerializer < Base
      private

      def build_subject
        Entities::PullRequestEntity.build(event.subject)
      end
    end
  end
end
