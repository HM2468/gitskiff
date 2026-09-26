# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestReviewRequested < Base
      private

      def collect
        add(metadata_user('target_user_id'), 'reviewer')
      end
    end
  end
end
