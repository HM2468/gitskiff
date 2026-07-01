# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestReviewRequested < Base
      def call
        target_id = event.metadata['target_user_id']
        return [] unless target_id

        user = User.find_by(id: target_id)
        filter([ user ])
      end
    end
  end
end
