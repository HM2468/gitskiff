# frozen_string_literal: true

module EventBus
  module Recipients
    class PullRequestCreated < Base
      private

      def collect
        add(subject.reviewer_users.to_a, 'reviewer')
      end
    end
  end
end
